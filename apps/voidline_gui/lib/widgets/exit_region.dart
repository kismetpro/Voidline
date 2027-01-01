import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_strings.dart';
import '../core/chain_strings.dart';
import '../core/country_strings.dart';
import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../state/exit_choice.dart';
import 'common.dart';

String regionLabel(AppStrings strings, ExitRegionSettings? region) {
  if (region == null || !region.enabled) return strings.get('off');
  if (region.automatic) return strings.countryName(region.country);
  final custom = region.custom;
  final helper = custom == null
      ? 'VPN Gate'
      : custom.source == ChainSource.tor
      ? [
          'Tor',
          if (custom.torCountry == null)
            strings.chain('tor_automatic')
          else
            strings.countryName(custom.torCountry!),
        ].join(' · ')
      : custom.source.label;
  return "${strings.get('region_manual')} · $helper";
}

String observedHelperLabel(AppStrings strings, String code) {
  final country = code.isEmpty
      ? strings.get('region_unknown')
      : strings.countryName(code);
  return "${strings.get('region_observed')} · $country";
}

/// Source kinds reported by the engine, named for display.
String regionSourceLabel(String kind) => switch (kind) {
  'ipv6' => 'IPv6',
  'proton' => 'Proton VPN',
  'vpngate' => 'VPN Gate',
  'openvpn' => 'OpenVPN',
  'wireguard' => 'WireGuard',
  'socks5' => 'SOCKS5',
  'tor' => 'Tor',
  _ => kind,
};

/// A live VPN Gate country choice also starts an idle, provisioned client.
/// Connected sessions already apply the change through the engine.
Future<bool> saveGateCountry(AppController app, ExitChange change) async {
  final intent = app.connectionIntent;
  bool canStart() =>
      (app.snapshot.phase == ConnectionPhase.disconnected ||
          app.snapshot.phase == ConnectionPhase.error) &&
      !app.connectionActionDisconnects &&
      !app.snapshot.pendingCleanup &&
      !app.needsDisconnectCleanup &&
      !app.stoppingLocally &&
      app.connectionActionEnabled &&
      app.identityState(change.profile.id).canConnect;
  final start = canStart();
  final saved =
      change.fields.isEmpty ||
      await app.saveNetwork(change.profile, changedFields: change.fields);
  if (saved &&
      start &&
      intent == app.connectionIntent &&
      sameExitInputs(app.activeProfile, change.profile) &&
      !app.networkShortcutsLocked &&
      canStart()) {
    await app.connectOrDisconnect();
  }
  return saved;
}

Future<bool> applyExitChoice(
  BuildContext context,
  AppController app,
  ExitChoice next,
) async {
  final s = app.strings;
  void tell(String message) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
  if (app.networkShortcutsLocked ||
      next is RegionExit && app.engineCapabilities?.exitRegion != true) {
    tell(s.get('region_locked'));
    return false;
  }
  final base = app.activeProfile;
  final change = exitChange(base, next);
  final country =
      next is ChainExit &&
      next.gate?.enabled == true &&
      next.gate!.country.isNotEmpty;
  if (change.fields.isEmpty && !country) return false;
  final previousError = app.lastError;
  final saved = country
      ? await saveGateCountry(app, change)
      : await app.saveNetwork(change.profile, changedFields: change.fields);
  // Home shows a new general error itself. A rejected save has no other
  // place on phones, where the old exit would just stay selected.
  if (!saved &&
      context.mounted &&
      (app.lastError == null || app.lastError == previousError)) {
    tell(app.networkSettingsMessage ?? s.get('settings_save_failed'));
  }
  return saved;
}

class ExitRegionEntry extends StatelessWidget {
  const ExitRegionEntry({
    required this.profile,
    required this.strings,
    required this.onTap,
    super.key,
  });
  final VoidlineProfile profile;
  final AppStrings strings;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LinkRow(
    key: const ValueKey('exit-region-entry'),
    icon: LucideIcons.mapPin,
    title: strings.get('region_title'),
    value: regionLabel(strings, profile.exitRegion),
    onTap: onTap,
  );
}
