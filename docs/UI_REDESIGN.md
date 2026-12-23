# Voidline UI/UX redesign

This record captures the audit, reference research, and resulting UI
architecture for the Prism UI / FlClash-based redesign.

## 1. Existing app audit

The Flutter client lived in `apps/usque_gui` and was built around a Material 3
theme (`core/usque_theme.dart`) with one shell (`screens/shell_screen.dart`)
and four sections:

- **Home**: connection hero, traffic chart, status details, chain summary,
  local proxy outputs.
- **Profiles**: scenes hub, accounts, endpoint subscriptions, scenario editor.
- **Proxy**: proxy listeners, chain proxy sources, VPN Gate browser, WireGuard,
  Proton VPN, routing and DNS editors.
- **Settings**: appearance, language, startup/tray/update, diagnostics,
  network quality, per-app proxy, advanced settings and about.

Every section mounts its own nested navigator (`SectionNavigator` /
`ProxySection`) so pushed subpages and unsaved-changes guards stay local.
Shared UI was concentrated in `widgets/common.dart` (page frames, panels,
content lists, action/link rows, status pills, banners, readouts), and dialogs
used `widgets/usque_dialog.dart`. State and platform contracts live in
`state/` and `services/` and are independent of the UI widget tree.

Platform behaviour that the redesign must keep intact:

- Desktop caption/window chrome (`WindowFrameScaffold`, title bar hit regions).
- Android TV D-pad/focus semantics and TV text input.
- Windows, macOS and Linux background-service/permission guidance.
- First-run handoff from onboarding to the shell.
- All existing IPC/engine/protocol/persistence paths and localized strings.

## 2. Reference research

### Prism UI

`third_party/prism_ui` pins Prism UI 0.2.0 (GPL-3.0, compatible with this
project's AGPL-3.0). Its design model was adopted directly:

- One seed colour generates Prism `ColorScheme` (`ColorStyle.vivid`) and
  `SurfaceLevel` hierarchy; the Material scheme is derived from the same
  scheme so legacy Material leaves match Prism surfaces.
- `PrismApp`'s context stack is installed in the Material app builder:
  `prism.Theme`, `ViewScope`, `MeasureScope`, `LiquidGlassScope`,
  `LiquidGlassHost` and `UiLocalizations`.
- Prism's superellipse shapes (`AppShape`), `Surface`, `Card`, `PressRegion`,
  `TonalButton` and `GlyphIcon` drive the new shared components; the adaptive
  navigation frame stays on Material `NavigationRail` / `NavigationBar` for
  keyboard, focus and platform contracts, themed through the Prism scheme,
  shapes and typography.
- The package's Flutter constraint is lowered to the repository's pinned SDK
  so the existing Windows engine recipe stays intact; source is vendored under
  `third_party/prism_ui` with its license and NOTICE retained.

### FlClash

FlClash's `lib/application.dart`, `lib/pages/home.dart`,
`lib/manager/app_manager.dart`, `lib/ui/scaffold/` and `lib/views/` showed the
patterns used here:

- An app-level stack above the navigator, one shared theme pair and glass host.
- A persistent desktop sidebar with a compact rail/extended layout and a
  floating bottom dock on phones, with content inset leaving room for the dock.
- Pages composed from a scaffold + grouped list/card primitives, with
  responsive desktop columns and phone stacking rather than scaling phone UI.
- Prism press feedback, superellipse corners, grouped surfaces and contextual
  overlays instead of Material ripples and outlined cards.

## 3. New UI architecture

- `lib/ui/voidline_prism.dart`: Prism theme/scope/localization bridge.
- `lib/ui/voidline_glyphs.dart`: custom navigation glyphs on Prism's stroke
  engine.
- `lib/core/usque_theme.dart`: unified Material + Prism theme generated from
  one seed through Prism's dynamic colour scheme; existing token extensions
  remain available for legacy code.
- `lib/widgets/common.dart`: app-level Prism component layer:
  - `PageFrame` / `SubPage` responsive page canvas and large-title header.
  - `Panel` on Prism `Card` with superellipse shape and press/focus feedback.
  - `ContentList` / `ContentGroup` as grouped Prism surfaces.
  - `ActionRow` on Prism `PressRegion`; `LinkRow` shares row metrics and
    semantic press/focus handling.
  - `StatusPill` / `WarningBanner` / `ReadoutRow` on Prism shape and semantic
    tokens.
- `lib/screens/shell_screen.dart`: the existing adaptive shell is kept for
  keyboard, focus, subpage and platform contracts, while its rail, bottom bar,
  brand header and controls are re-themed through the Prism seed/surface/shape
  system (including superellipse indicators and Prism typography). Section
  shortcuts, back handling, subpage state and native network-action guards are
  preserved.
- `third_party/prism_ui`: vendored Prism UI 0.2.0. Its Flutter constraint is
  lowered to the repository's pinned SDK and `ScrollCacheExtent` is imported
  from `package:flutter/rendering.dart` explicitly for that SDK version; its
  GPL-3.0 license and NOTICE remain in place and the license is shown in the
  app's license registry.

All existing screens inherit the new frame, surfaces, typography, spacing,
shapes, light/dark schemes and motion through these shared layers; the
business controllers, services, models, IPC contracts and platform runners are
unchanged.

## 4. Responsive and accessibility rules

- Breakpoints: 760 px shell rail breakpoint, 1180 px extended sidebar
  breakpoint, 600 px compact gutter threshold; large text (>150%) stacks
  headers and values.
- Touch: Prism press regions, 48 px minimum targets on new controls.
- Keyboard/remote: focus rings, arrow navigation, Escape/Alt+Left and
  Ctrl/Cmd+1–4 section shortcuts retained.
- Light/dark themes share one seed and Prism surface ladder; semantic status
  colours keep the contrast-safe `UsqueColors` values.
- Reduced motion: existing `UsqueMotion` guards and Prism motion durations are
  respected.

## 5. Verification

Cloud-only Flutter checks remain the source of truth (local workstations do not
run Flutter builds). Verified with the Dev workflow:
`format`, `analyze`, widget tests, Linux and Windows golden comparisons, and
Linux preview compile. Golden images are regenerated through the Dev
workflow's `update_goldens` artifact job and reviewed before commit.
