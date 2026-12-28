# Voidline Material 3 Expressive frontend

This document records the frontend rebuild that replaced the legacy custom
instrument design system with a Material 3 Expressive architecture.

## Removed legacy design layer

The previous frontend theme, motion tokens and shared component primitives
were deleted:

- `apps/voidline_gui/lib/core/voidline_theme.dart` (custom Material 2/3 hybrid
  palette and typography)
- `apps/voidline_gui/lib/core/voidline_motion.dart` (bespoke page transitions)
- `apps/voidline_gui/lib/widgets/common.dart` (the old page frame, panels,
  flat lists and rows)

The replacement lives under `apps/voidline_gui/lib/ui/`:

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

- **Colour**: a Voidline blue seed (`#0B57D0`) expanded into complete
  Material 3 tonal schemes for light and dark. The built-in light primary is
  `#0056D2` on a `#FAF8FF` canvas and the dark primary is `#B2C5FF` on a
  `#10131C` canvas, with literal surface, container, outline and semantic roles
  shared with the native Windows chrome. When Dynamic color is enabled,
  `VoidlineDynamicColorHost` resolves Material You (Monet) colours on Android
  from the wallpaper `CorePalette`, or builds a vibrant seeded scheme from the
  system accent colour on Windows, macOS and GTK desktops; both light and dark
  results are harmonised and stripped of elevation tint, and any failure leaves
  the built-in blue theme intact.
- **Brand and logo**: the mark is a vector lightning-shaped "V" — sharp
  forward-leaning strokes that read as both the Voidline initial and a speed
  bolt. `VoidlineLogoMark` in `lib/widgets/voidline_logo.dart` owns the shared
  vector path (`pathData`) and `buildPath()`; `assets/branding/voidline-logo.svg`
  and `assets/branding/voidline-mark.svg` export the same geometry with
  `currentColor`. `VoidlineLogo` paints the mark inside a circular gradient badge
  derived from the active `ColorScheme` (primary into a tint of tertiary), so
  the glyph colour follows both the blue palette and Monet dynamic colour.
  `python3 tool/generate_brand_assets.py` derives the Android vector adaptive and
  monochrome icons, notification icon, TV banner, macOS AppIcon/MenuBar assets
  and Windows ICO from the blue brand palette; `packaging/windows/setup/tokens.json`
  keeps the native setup token contract in sync with `ui/voidline_theme.dart`.
- **Shape**: rounded Material 3 Expressive geometry — 24 px cards, 16 px
  controls, 12 px chips, stadium buttons and navigation indicators.
- **Typography**: Space Grotesk display, Manrope UI body, IBM Plex Mono for
  machine values, scaled to Material 3 roles with emphasized weights.
- **Surfaces**: tonal grouped cards (M3E card lists) replace flat outlined
  rows; panels use soft tonal fills, subtle elevation and pill accents.
- **Home**: a modern adaptive layout built from tonal `Panel` cards. Desktop
  Home places the gradient session hero beside the output controls and gives
  the live traffic card the remaining window height; phone Home keeps the
  compact header, chain summary, a tonal gradient connection hero, the traffic
  card and protection details. Session controls and diagnostics stay one tap
  away without adding a second navigation level.
- **Chain proxy**: the Chain proxy destination is the full, self-contained
  chain page. The library, file/clipboard import, proxy add, credentials,
  rename, delete, WARP WireGuard generation, Proton VPN and VPN Gate operations
  all live inline on the Chain proxy tab with no secondary configuration page
  or Settings hand-off. Every live switch, node/profile choice, import
  "Save and select" and WARP endpoint edit saves immediately through
  `saveNetwork` — there is no apply bar and no confirmation dialog. A fixed
  `ChainStatusTray` reports progress and recovery inline: prepare progress with
  cancel, retry for a failed save, the `chain-l4-conflict` action to turn off L4
  and apply, and dismissal that restores the saved baseline. The saved-scene
  editor keeps its draft model with `SaveChangesBar` and the unsaved-changes
  guard for scene-only edits.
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
  and protection chips; settings are grouped for both newcomers and advanced
  users — **Profiles** (Scenes, Subscriptions when supported, Manage
  accounts), **Connection protection** (auto-connect, Kill Switch, Always-on
  VPN, Advanced), **Proxy & routing** (Proxy, Bypass settings, Per-app proxy),
  **Tools** (Network quality, Diagnostics) and **Application** (theme, Dynamic
  color, language, start on boot, hide from recents, close to tray, quick
  settings tile, updates and **About Voidline**). Groups use tonal icon plates
  on link rows and section icons beside group labels.
- **Scenes and Accounts**: album-style 44 px tonal icon plates, rounded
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
- **Streamlined navigation**: the shell has three destinations — Home, Chain
  proxy and Settings. Profiles and Proxy are no longer primary pages; scenes
  and accounts live under Settings → Profiles, and shared proxy, listener,
  routing, bypass and per-app settings live under Settings → Proxy & routing.
  Desktop shortcuts (`Ctrl/Cmd+1–3`) and the adaptive rail/bottom bar follow the
  three destinations while keeping a fixed rail width for long localized
  labels.
- **Home layout pass**: desktop Home keeps the session hero, output controls
  and live traffic card without the local-proxy address block; session metrics
  sit in a responsive row, and phone Home keeps the compact header, chain
  summary, traffic and protection details.
- **Immediate chain proxy actions**: profile selection, node selection,
  switches, import and WARP endpoint edits on the Chain proxy destination apply
  and persist immediately; the bottom `ChainStatusTray` replaces the old apply
  bar for live status, retries and L4 conflict recovery. Only the saved-scene
  editor still drafts edits before saving.

## Verification

Cloud-only Flutter checks remain the source of truth. The Dev workflow adds
manual `analyze_dart`, `test_dart` and `update_pub_lock` jobs alongside
`format_dart`, `update_goldens` and `cloud_build`. Golden baselines are
regenerated through the `update_goldens` artifact job and reviewed before
commit; the native Windows setup token test now reads the Material 3
Expressive tokens from `ui/voidline_theme.dart`.

The Voidline refresh (blue palette, Monet dynamic colour, vector lightning V
logo, immediate chain-proxy actions and package identifier rename) was authored
in a source-only environment that forbids running Flutter, native builds,
tests or analyzers. Only read-only checks were run there: `git diff --check`,
Dart syntax parsing of changed files, Python `ast.parse` and XML parsing,
`tool/check_repository_policy.py`, and
`tool/generate_diagnostics_contract.py --check`. Flutter tests, analysis,
golden baselines, README screenshots/banners and platform packages still need
to be regenerated and validated in the cloud workflow before release.
