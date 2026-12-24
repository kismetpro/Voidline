# Voidline Material 3 Expressive frontend

This document records the frontend rebuild that replaced the legacy custom
instrument design system with a Material 3 Expressive architecture.

## Removed legacy design layer

The previous frontend theme, motion tokens and shared component primitives
were deleted:

- `apps/usque_gui/lib/core/usque_theme.dart` (custom Material 2/3 hybrid
  palette and typography)
- `apps/usque_gui/lib/core/usque_motion.dart` (bespoke page transitions)
- `apps/usque_gui/lib/widgets/common.dart` (the old page frame, panels,
  flat lists and rows)

The replacement lives under `apps/usque_gui/lib/ui/`:

- `voidline_theme.dart`: Material 3 Expressive palette, typography, shapes,
  component themes and the `VoidlineThemeScope` bridge.
- `voidline_motion.dart`: expressive durations and springs, fade-through
  switchers and entrance transitions.
- `components.dart`: the new shared component layer (`PageFrame`, `SubPage`,
  `Panel`, `ContentSection`, `ContentList`, `ContentGroup`, `ActionRow`,
  `LinkRow`, `StatusPill`, `WarningBanner`, `ReadoutRow`, …).

Business state, controllers, models, persistence, engine IPC, localization and
platform runners are unchanged.

## Libraries

- **material_ui 1.2.0** — the official standalone Flutter Material library.
  Every Flutter Material import in `lib/` and `test/` now resolves through
  `package:material_ui/material_ui.dart`, and localization delegates use its
  `GlobalMaterialLocalizations.delegates`.
- **material_3_expressive 1.1.2** — M3E components and tokens. Shared list
  surfaces use `M3ECard`, the loading state uses the morphing
  `M3ELoadingIndicator`, and `M3EThemeData`/`M3ETheme` are installed alongside
  the Material app so M3E widgets share the same tone palette and type scale.
- **material_expressive 0.10.1** — vendored under
  `third_party/material_expressive-0.10.1` (MIT) with its Flutter/Dart
  constraints aligned to the repository's pinned Flutter 3.44.7 SDK and with
  `material_ui` pinned to the 1.2.0 release line. It provides the expressive
  theme tokens, component themes (`ExpressiveComponentThemes.apply`), rounded
  shape tokens and expressive component behaviors.

All libraries are compatible with the repository's pinned Flutter 3.44.7
engine recipe.

## Visual language

- **Colour**: one warm ember seed (#B4460A) expanded into complete Material 3
  tonal schemes for light and dark, with literal surface, container, outline
  and semantic roles shared with the native Windows chrome. Light surfaces use
  warm off-whites; dark surfaces use warm charcoal.
- **Shape**: rounded Material 3 Expressive geometry — 24 px cards, 16 px
  controls, 12 px chips, stadium buttons and navigation indicators.
- **Typography**: Space Grotesk display, Manrope UI body, IBM Plex Mono for
  machine values, scaled to Material 3 roles with emphasized weights.
- **Surfaces**: tonal grouped cards (M3E card lists) replace flat outlined
  rows; panels use soft tonal fills, subtle elevation and pill accents.
- **Home**: a modern single-column layout with a full-width gradient hero
  card, a responsive three-tile quick-controls strip, tonal traffic rate
  tiles and a quieter flat connection dial with a larger power control.
  Desktop and narrow windows share the same stacked rhythm; phone Home wraps
  the connection hero in a tonal card while keeping the compact header,
  chain summary, traffic and protection details.
- **Chain proxy**: the Chain proxy destination is now the full, self-contained
  chain page. The library, file/clipboard import, proxy add, credentials,
  rename, delete, WARP WireGuard generation, Proton VPN and VPN Gate operations
  all live inline on the Chain proxy tab with no secondary configuration page
  or Settings hand-off. Draft edits and page switches still use the shared
  unsaved-changes guard, while the scenario editor keeps its subpage back
  behaviour.
- **Native dropdowns**: every app dropdown now uses Material 3 native
  `DropdownMenu` through `VoidlineDropdown` / `VoidlineDropdownFormField`,
  matching text-field height, announced field and value semantics, select-only
  tap menus, keyboard and D-pad selection with visible highlight, focus
  traversal out of closed fields, and system-back dismissal of an open menu.
  The legacy `FieldDropdown` and all `DropdownButton` /
  `DropdownButtonFormField` usages are gone.
- **Shell**: tonal Material 3 navigation rail/bar with pill indicators,
  emphasized brand wordmark, fade-through section changes and soft fade-lift
  subpage transitions. Keyboard shortcuts, D-pad traversal, subpage guards and
  platform contracts are preserved.
- **Settings**: overview hero card with the active account, connection phase
  and protection chips; tonal icon plates on link rows; section icons beside
  group labels.
- **Profiles and Accounts**: album-style 44 px tonal icon plates, rounded
  selected-row surfaces, status glyphs and an expressive empty-scenes card.
- **Diagnostics and Network quality**: hero run/verdict cards, metric tiles
  for diagnostic counts, card-per-category check results, tonal result cards,
  chip summaries, and card-per-metric quality sections.
- **Proxy, Advanced and Geo settings**: matching group icons, tonal link
  plates and shared section rhythm.
- **Dialogs and loading**: 28 px expressive dialog surfaces with tonal icon
  plates, pill action buttons and the morphing M3E loading indicator.
- **Onboarding**: uses the new theme, tonal brand gradient, pill actions and
  the existing hand-off animation.
- **Shared components**: `ExpressiveHeroCard` (M3E card with material_expressive
  icon plate and metadata chips), `MetricTile`, `MetaChip`, and the unified
  neutral `RowLeadingIcon` used across LinkRows, switch rows, settings pickers
  and section headings. Accent fills are reserved for active/selected states.
- **Minimal pass**: removed decorative group-label icons, neutralised metadata
  chips and row leading icons, tightened group spacing, compacted hero cards,
  simplified quality readouts to plain label/value columns, turned the log
  export into a compact card, and aligned hero trailing controls to the card
  edge. Settings' account hero now opens Accounts directly.
- **Robustness**: hero chips and trailing controls wrap or stack at 200% text
  and narrow widths; diagnostics metrics stay readable; settings/switch rows
  share one title column; long network-quality labels keep their protocol
  names.
- **Streamlined navigation**: the shell now has three destinations — Home,
  Chain proxy and Settings. Profiles and Proxy are no longer primary pages;
  their configuration moved into Settings: scenes and accounts under the
  configuration group, and shared proxy/listener/authentication settings plus
  the full chain-proxy editor under proxy and routing. Desktop shortcuts and
  the adaptive rail/bottom bar follow the three destinations while keeping a
  fixed rail width for long localized labels.
- **Home layout pass**: desktop Home keeps the session hero, quick output
  switches and live traffic card without the local-proxy address block;
  session metrics sit in a responsive three-column row, and phone Home keeps
  the compact header, chain summary, traffic and protection details.

## Verification

Cloud-only Flutter checks remain the source of truth. The Dev workflow adds
manual `analyze_dart`, `test_dart` and `update_pub_lock` jobs alongside
`format_dart`, `update_goldens` and `cloud_build`. Golden baselines are
regenerated through the `update_goldens` artifact job and reviewed before
commit; the native Windows setup token test now reads the Material 3
Expressive tokens from `ui/voidline_theme.dart`.
