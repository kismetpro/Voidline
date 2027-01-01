import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/services/update_downloader.dart';

class _CacheEngine implements EngineClient {
  @override
  Future<NetworkQualitySnapshot?> getNetworkQuality() async => null;

  @override
  Future<EngineCapabilities?> getCapabilities() async => null;
  _CacheEngine(this.path);

  final String path;

  @override
  Future<String> getUpdateCacheDirectory() async => path;

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnavailableCache extends _CacheEngine {
  _UnavailableCache() : super('');

  @override
  Future<String> getUpdateCacheDirectory() async {
    throw const EngineException(
      'UPDATE_PLATFORM_UNSUPPORTED',
      'No update cache on this platform.',
    );
  }
}

UpdatePackage _package(Uri uri, int size) => UpdatePackage(
  name: 'voidline-v0.4.2-android-arm64-v8a.apk',
  downloadUrl: uri.toString(),
  size: size,
  sha256: List<String>.filled(32, 'a5').join(),
  platform: 'android',
  variant: 'arm64-v8a',
);

class _ClosingClient implements HttpClient {
  final HttpClient inner = HttpClient();
  int closes = 0;
  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;
  @override
  Future<HttpClientRequest> getUrl(Uri uri) => inner.getUrl(uri);
  @override
  void close({bool force = false}) {
    closes++;
    inner.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingSink implements IOSink {
  @override
  void add(List<int> bytes) {}
  @override
  Future<void> flush() async => throw StateError('primary flush failure');
  @override
  Future<void> close() async => throw StateError('secondary close failure');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory root;
  late HttpServer server;
  late UpdateDownloader downloader;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('voidline-update-test-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    downloader = UpdateDownloader(
      _CacheEngine(root.path),
      uriPolicy: (uri, initial) =>
          uri.host == InternetAddress.loopbackIPv4.address,
    );
  });

  tearDown(() async {
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  test(
    'sink failure still closes and detaches the client and preserves the primary error',
    () async {
      server.listen((request) async {
        request.response.contentLength = 1;
        request.response.add([1]);
        await request.response.close();
      });
      final client = _ClosingClient();
      final cancellation = UpdateDownloadCancellation();
      final faulty = UpdateDownloader(
        _CacheEngine(root.path),
        clientFactory: () => client,
        sinkFactory: (_) => _FailingSink(),
        uriPolicy: (uri, _) => uri.host == '127.0.0.1',
      );
      await expectLater(
        faulty.download(
          _package(Uri.parse('http://127.0.0.1:${server.port}/asset'), 1),
          onProgress: (_, _) {},
          cancellation: cancellation,
        ),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'primary error',
            contains('primary flush failure'),
          ),
        ),
      );
      expect(client.closes, 1);
      cancellation.cancel();
      expect(client.closes, 1);
      expect(await root.list().toList(), isEmpty);
    },
  );

  test(
    'streams determinate progress and atomically publishes the package',
    () async {
      final bytes = List<int>.generate(8192, (index) => index & 0xff);
      server.listen((request) async {
        request.response.contentLength = bytes.length;
        request.response.add(bytes.sublist(0, 4096));
        request.response.add(bytes.sublist(4096));
        await request.response.close();
      });
      final progress = <int>[];
      final partialPath = await downloader.download(
        _package(
          Uri.parse('http://127.0.0.1:${server.port}/asset'),
          bytes.length,
        ),
        cancellation: UpdateDownloadCancellation(),
        onProgress: (downloaded, total) => progress.add(downloaded),
      );

      expect(partialPath, endsWith('.part'));
      expect(await File(partialPath).readAsBytes(), bytes);
      final destinationPath = partialPath.substring(0, partialPath.length - 5);
      expect(await File(destinationPath).exists(), isFalse);
      final path = await downloader.publish(
        partialPath,
        _package(
          Uri.parse('http://127.0.0.1:${server.port}/asset'),
          bytes.length,
        ),
      );
      expect(await File(path).readAsBytes(), bytes);
      expect(progress.first, 0);
      expect(progress.last, bytes.length);
      expect(await File(partialPath).exists(), isFalse);
    },
  );

  test('only publication replaces an existing verified package', () async {
    final package = _package(Uri.parse('http://127.0.0.1:${server.port}/'), 2);
    final existing = File('${root.path}/${package.name}');
    await existing.writeAsBytes([1, 2]);
    var attempts = 0;
    server.listen((request) async {
      request.response.add(++attempts == 1 ? [3] : [3, 4]);
      await request.response.close();
    });
    Future<String> retry() => downloader.download(
      package,
      cancellation: UpdateDownloadCancellation(),
      onProgress: (_, _) {},
    );

    await expectLater(retry(), throwsA(isA<UpdateDownloadException>()));
    expect(await existing.readAsBytes(), [1, 2]);
    final partial = await retry();
    expect(await existing.readAsBytes(), [1, 2]);
    await downloader.publish(partial, package);
    expect(await existing.readAsBytes(), [3, 4]);
  });

  test('discard removes only direct children of the update cache', () async {
    final cache = await root.createTemp('cache-');
    final nested = await cache.createTemp('nested-');
    final cleaner = UpdateDownloader(_CacheEngine(cache.path));
    const name = 'voidline-v0.4.2-windows-x64-v2.msi';
    final sep = Platform.pathSeparator;
    final outside = await File('${root.path}$sep$name').create();
    final other = await File('${nested.path}$sep$name').create();
    final owned = await File('${cache.path}$sep$name.part').create();

    await cleaner.discard('${cache.path}$sep..$sep$name');
    await cleaner.discard(other.path);
    await cleaner.discard(owned.path);
    expect(await outside.exists(), isTrue);
    expect(await other.exists(), isTrue);
    expect(await owned.exists(), isFalse);
  });

  test('startup cleanup tolerates unavailable update storage', () async {
    final unavailable = UpdateDownloader(_UnavailableCache());
    await unavailable.cleanupStale();
    final package = _package(
      Uri.parse(
        'https://github.com/kismetpro/Voidline/releases/download/v0.4.2/'
        'voidline-v0.4.2-android-arm64-v8a.apk',
      ),
      2,
    );
    Future<String> download(UpdateDownloadCancellation token) => unavailable
        .download(package, cancellation: token, onProgress: (_, _) {});
    await expectLater(
      download(UpdateDownloadCancellation()..cancel()),
      throwsA(isA<UpdateDownloadCancelled>()),
    );
    await expectLater(
      download(UpdateDownloadCancellation()),
      throwsA(isA<EngineException>()),
    );
  });

  test('size mismatch fails closed and deletes the partial file', () async {
    server.listen((request) async {
      request.response.contentLength = 3;
      request.response.add(<int>[1, 2, 3]);
      await request.response.close();
    });
    final package = _package(
      Uri.parse('http://127.0.0.1:${server.port}/asset'),
      4,
    );

    await expectLater(
      downloader.download(
        package,
        cancellation: UpdateDownloadCancellation(),
        onProgress: (_, _) {},
      ),
      throwsA(isA<UpdateDownloadException>()),
    );
    expect(await File('${root.path}/${package.name}').exists(), isFalse);
    expect(await File('${root.path}/${package.name}.part').exists(), isFalse);
  });

  test(
    'cancellation closes the transfer and removes the partial file',
    () async {
      final firstChunkSent = Completer<void>();
      server.listen((request) async {
        request.response.contentLength = 64 * 1024;
        request.response.add(List<int>.filled(1024, 7));
        await request.response.flush();
        firstChunkSent.complete();
        await Future<void>.delayed(const Duration(seconds: 2));
        request.response.add(List<int>.filled(63 * 1024, 8));
        await request.response.close();
      });
      final cancellation = UpdateDownloadCancellation();
      final package = _package(
        Uri.parse('http://127.0.0.1:${server.port}/asset'),
        64 * 1024,
      );
      final future = downloader.download(
        package,
        cancellation: cancellation,
        onProgress: (_, _) {},
      );
      await firstChunkSent.future;
      cancellation.cancel();

      await expectLater(future, throwsA(isA<UpdateDownloadCancelled>()));
      expect(await File('${root.path}/${package.name}.part').exists(), isFalse);
    },
  );

  test('redirect response bodies time out and remove partial files', () async {
    final releaseResponse = Completer<void>();
    server.listen((request) async {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(HttpHeaders.locationHeader, '/asset');
      request.response.write('redirect body never completes');
      await request.response.flush();
      try {
        await releaseResponse.future;
        await request.response.close();
      } on Object {
        // The downloader force-closes the timed-out connection.
      }
    });
    final timeoutDownloader = UpdateDownloader(
      _CacheEngine(root.path),
      responseTimeout: const Duration(milliseconds: 100),
      uriPolicy: (uri, initial) =>
          uri.host == InternetAddress.loopbackIPv4.address,
    );
    final package = _package(
      Uri.parse('http://127.0.0.1:${server.port}/redirect'),
      1,
    );

    try {
      await expectLater(
        timeoutDownloader.download(
          package,
          cancellation: UpdateDownloadCancellation(),
          onProgress: (_, _) {},
        ),
        throwsA(isA<UpdateDownloadException>()),
      );
    } finally {
      if (!releaseResponse.isCompleted) releaseResponse.complete();
    }
    expect(await File('${root.path}/${package.name}.part').exists(), isFalse);
  });

  test('stale managed packages are deleted after seven days', () async {
    final stale = File('${root.path}/voidline-v0.2.1-android-arm64-v8a.apk');
    final recent = File('${root.path}/voidline-v0.2.2-android-arm64-v8a.apk');
    await stale.writeAsBytes(<int>[1]);
    await recent.writeAsBytes(<int>[2]);
    await stale.setLastModified(
      DateTime.now().subtract(const Duration(days: 8)),
    );

    await downloader.cleanupStale();

    expect(await stale.exists(), isFalse);
    expect(await recent.exists(), isTrue);
  });

  test(
    'production policy rejects packages outside the exact repository path',
    () async {
      final productionDownloader = UpdateDownloader(_CacheEngine(root.path));
      final package = UpdatePackage(
        name: 'voidline-v0.4.2-android-arm64-v8a.apk',
        downloadUrl:
            'https://attacker.invalid/releases/download/v0.4.2/voidline-v0.4.2-android-arm64-v8a.apk',
        size: 1,
        sha256: List<String>.filled(32, 'a5').join(),
        platform: 'android',
        variant: 'arm64-v8a',
      );

      await expectLater(
        productionDownloader.download(
          package,
          cancellation: UpdateDownloadCancellation(),
          onProgress: (_, _) {},
        ),
        throwsA(isA<UpdateDownloadException>()),
      );
    },
  );
}
