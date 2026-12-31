import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/state/endpoint_subscriptions_controller.dart';

import 'endpoint_subscriptions_test.dart' show SubscriptionTestEngine;

const _supported = EngineCapabilities(endpointSubscriptions: true);

class _SlowCatalog extends SubscriptionTestEngine {
  final release = Completer<void>();
  bool blocked = false;

  @override
  Future<Map<String, Object?>> endpointSubscriptionCommand(
    Map<String, Object?> request,
  ) async {
    subCalls.add(request);
    if (blocked) await release.future;
    if (request['known_revision'] == 'stable') {
      return {
        'unchanged': true,
        'revision': 'stable',
        'active_account_id': storedActiveProfileId,
      };
    }
    return {...catalogPayload(), 'revision': 'stable'};
  }
}

void main() {
  test('failed downloads reload the revision and clear progress', () async {
    final engine = SubscriptionTestEngine();
    addTearDown(engine.closeEvents);
    const id = 'sub-free-a';
    const code = 'SUBSCRIPTION_TIMEOUT';
    var downloads = 0;
    final controller = EndpointSubscriptionsController((request) async {
      if (request['action'] == 'refresh') {
        downloads++;
        engine.subscriptions.first.addAll({
          'revision': 'rev-2',
          'last_refresh_error': code,
          'next_refresh_at_unix_ms': 3600000,
        });
        throw const EngineException(code, 'Download timed out');
      }
      return {
        ...engine.catalogPayload(),
        if (downloads == 0) 'refreshing_subscription_ids': [id],
      };
    })..setCapabilities(_supported);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.isRefreshing(id), true);
    expect((await controller.refreshSubscription(id)).errorCode, code);
    await Future<void>.delayed(Duration.zero);
    expect(downloads, 1);
    expect(controller.isRefreshing(id), false);
    final updated = controller.catalog!.byId(id)!;
    expect(updated.revision, 'rev-2');
    expect(updated.lastRefreshError, code);
    expect(updated.nextRefreshAtUnixMs, 3600000);
  });

  test('an incomplete list cannot erase the accepted catalogue', () async {
    final engine = SubscriptionTestEngine();
    addTearDown(engine.closeEvents);
    var reads = 0;
    final controller = EndpointSubscriptionsController((_) async {
      if (++reads == 1) return engine.catalogPayload();
      return {'revision': 'incomplete'};
    })..setCapabilities(_supported);
    addTearDown(controller.dispose);
    await controller.refresh();
    final original = controller.catalog;
    await controller.refresh();
    expect(controller.catalog, same(original));
    expect(controller.errorCode, isNotNull);
  });

  testWidgets('60 observations during a slow list cause just one follow-up', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboarding_complete': true});
    final engine = _SlowCatalog();
    addTearDown(engine.closeEvents);
    final app = AppController(engine);
    await app.initialize();
    addTearDown(app.dispose);
    await tester.pump();
    final subscriptions = app.endpointSubscriptions.catalog!.subscriptions;
    final baseline = app.endpointSubscriptions.debugListStats;
    engine.subCalls.clear();
    engine.blocked = true;
    void observe(int sequence) => app.networkSettings.accept(
      NetworkSettingsState(sourceEpoch: 'session', sequence: sequence),
    );
    for (var i = 1; i <= 60; i++) {
      observe(i);
      await tester.pump();
    }
    expect(engine.subCalls, hasLength(1));
    engine.release.complete();
    await tester.pump();
    observe(60);
    await tester.pump(const Duration(seconds: 1));
    expect(app.networkSettings.state!.sequence, 60);
    expect(engine.subCalls, hasLength(2));
    expect(
      engine.subCalls,
      everyElement({'action': 'list', 'known_revision': 'stable'}),
    );
    expect(
      app.endpointSubscriptions.catalog!.subscriptions,
      same(subscriptions),
    );
    expect(app.endpointSubscriptions.debugListStats, (
      fullLists: baseline.fullLists,
      revisionHits: baseline.revisionHits + 2,
      followUps: baseline.followUps + 1,
    ));
  });

  test(
    'a queued explicit read covers prior invalidations even after failure',
    () async {
      final calls = <Map<String, Object?>>[];
      final blocked = Completer<Map<String, Object?>>();
      final entered = Completer<void>();
      final controller = EndpointSubscriptionsController((request) async {
        calls.add(request);
        if (calls.length == 2) {
          entered.complete();
          return blocked.future;
        }
        return {'revision': 'r${calls.length}', 'subscriptions': []};
      })..setCapabilities(_supported);
      addTearDown(controller.dispose);
      await controller.refresh();
      controller.observeSettings();
      await entered.future;
      controller.observeSettings();
      final forced = controller.refresh(force: true);
      controller.observeSettings();
      blocked.completeError(StateError('stale connection'));
      await forced;
      await Future<void>.delayed(Duration.zero);
      expect(calls, [
        {'action': 'list'},
        {'action': 'list', 'known_revision': 'r1'},
        {'action': 'list'},
      ]);
      expect(controller.catalog!.revision, 'r3');
      expect(controller.errorCode, isNull);
    },
  );

  test(
    'an invalid unchanged reply triggers a full read before applying metadata',
    () async {
      final calls = <Map<String, Object?>>[];
      final controller = EndpointSubscriptionsController((request) async {
        calls.add(request);
        if (request.containsKey('known_revision')) {
          return {
            'revision': 'other',
            'unchanged': true,
            'active_account_id': 'stale',
          };
        }
        return {
          'revision': 'r${calls.length}',
          'subscriptions': [],
          'active_account_id': 'current',
        };
      })..setCapabilities(_supported);
      addTearDown(controller.dispose);
      await controller.refresh();
      controller.observeSettings();
      await controller.refresh();
      expect(calls, hasLength(3));
      expect(calls.last, {'action': 'list'});
      expect(controller.catalog!.revision, 'r3');
      expect(controller.catalog!.activeAccountId, 'current');
    },
  );

  test(
    'a concurrent refresh supersedes both a late list and its retry',
    () async {
      final entered = [Completer<void>(), Completer<void>()];
      final blocked = [Completer<void>(), Completer<void>()];
      var lists = 0;
      final controller = EndpointSubscriptionsController((request) async {
        if (request['action'] == 'refresh') {
          return {'revision': request['id'], 'subscriptions': []};
        }
        final index = lists++;
        if (index == 0) return {'revision': 'initial', 'subscriptions': []};
        if (index == 3) return {'revision': 'new1', 'unchanged': true};
        entered[index - 1].complete();
        await blocked[index - 1].future;
        return {'revision': 'old', 'subscriptions': []};
      })..setCapabilities(_supported);
      addTearDown(controller.dispose);
      controller.addListener(
        () => expect(controller.catalog?.revision, isNot('old')),
      );
      await controller.refresh();
      controller.observeSettings();
      for (var i = 0; i < 2; i++) {
        await entered[i].future;
        await controller.refreshSubscription('new$i');
        blocked[i].complete();
      }
      await Future<void>.delayed(Duration.zero);
      expect(controller.catalog!.revision, 'new1');
      expect(controller.debugListStats, (
        fullLists: 1,
        revisionHits: 1,
        followUps: 1,
      ));
    },
  );

  for (final cancelFirst in [true, false]) {
    test('refresh retry keeps progress (cancelFirst=$cancelFirst)', () async {
      final first = Completer<Map<String, Object?>>();
      final second = Completer<Map<String, Object?>>();
      final cancel = Completer<Map<String, Object?>>();
      var downloads = 0;
      final controller = EndpointSubscriptionsController((request) async {
        if (request['action'] == 'refresh') {
          return ++downloads == 1 ? first.future : second.future;
        }
        if (request['action'] == 'cancel_refresh') return cancel.future;
        return {'revision': 'initial', 'subscriptions': []};
      })..setCapabilities(_supported);
      addTearDown(controller.dispose);
      await controller.refresh();
      final original = controller.refreshSubscription('a');
      final stopping = controller.cancelRefresh('a');
      if (cancelFirst) {
        cancel.complete({'revision': 'stopped', 'subscriptions': []});
        await stopping;
      } else {
        first.complete({'revision': 'done', 'subscriptions': []});
        await original;
      }
      expect(controller.isRefreshing('a'), isFalse);
      final retry = controller.refreshSubscription('a');
      if (cancelFirst) {
        first.completeError(StateError('old download failed'));
        expect((await original).errorCode, 'SUBSCRIPTION_CANCELLED');
      } else {
        cancel.complete({'revision': 'stopped', 'subscriptions': []});
        await stopping;
      }
      expect(controller.isRefreshing('a'), isTrue);
      expect(controller.errorCode, isNull);
      second.complete({'revision': 'new', 'subscriptions': []});
      expect((await retry).ok, isTrue);
      expect(controller.catalog?.revision, 'new');
      expect(controller.isRefreshing('a'), isFalse);
    });
  }

  for (final delayed in ['refresh', 'cancel_refresh']) {
    test('a late $delayed reply cannot undo a subscription deletion', () async {
      final engine = SubscriptionTestEngine();
      addTearDown(engine.closeEvents);
      final pending = Completer<Map<String, Object?>>();
      final controller = EndpointSubscriptionsController((request) async {
        if (request['action'] == delayed) return pending.future;
        if (request['action'] == 'delete') {
          engine.subscriptions.removeWhere((sub) => sub['id'] == request['id']);
        }
        return engine.catalogPayload();
      })..setCapabilities(_supported);
      addTearDown(controller.dispose);
      await controller.refresh();
      final older = engine.catalogPayload();
      final download = delayed == 'refresh'
          ? controller.refreshSubscription('sub-free-b')
          : controller.cancelRefresh('sub-free-b');
      final deleted = await controller.deleteSubscription(
        id: 'sub-free-a',
        expectedRevision: 'rev-1',
      );
      expect(deleted.ok, isTrue);
      final seen = <String?>[];
      controller.addListener(() {
        seen.add(controller.catalog?.byId('sub-free-a')?.id);
      });
      engine.subscriptions.first['revision'] = 'rev-2';
      pending.complete(older);
      await download;
      await Future<void>.delayed(Duration.zero);
      expect(seen, isNotEmpty);
      expect(seen, isNot(contains('sub-free-a')));
      expect(controller.catalog?.byId('sub-free-b')?.revision, 'rev-2');
    });
  }

  test(
    'capability loss retires the old result and queued observation',
    () async {
      final entered = Completer<void>();
      final blocked = Completer<Map<String, Object?>>();
      var reads = 0;
      final controller = EndpointSubscriptionsController((request) async {
        if (++reads == 1) {
          entered.complete();
          return blocked.future;
        }
        return {'revision': 'new', 'subscriptions': []};
      })..setCapabilities(_supported);
      addTearDown(controller.dispose);
      controller.addListener(
        () => expect(controller.catalog?.revision, isNot('old')),
      );
      await entered.future;
      final oldRead = controller.refresh();
      controller.observeSettings();
      controller.setCapabilities(null);
      controller.setCapabilities(_supported);
      // The new engine must be usable even if the old one never replies.
      await Future<void>.delayed(Duration.zero);
      expect(controller.catalog?.revision, 'new');
      expect(controller.loading, false);
      blocked.complete({'revision': 'old', 'subscriptions': []});
      await oldRead;
      await Future<void>.delayed(Duration.zero);
      expect(controller.catalog!.revision, 'new');
      expect(reads, 2);
    },
  );
}
