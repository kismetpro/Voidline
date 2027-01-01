# Regular Lucide font package

Source: [lucide_icons_flutter 4.0.5](https://pub.dev/packages/lucide_icons_flutter/versions/4.0.5),
from [the upstream repository](https://github.com/vqh2602/lucide-flutter-main).
The hosted package archive SHA-256 is
`2e334dc01ad910044085cdb9a1b63ca0ef03123cad66aa74a62e28b24ab2c1d2`.

## Original file hashes

| File | SHA-256 |
| --- | --- |
| `pubspec.yaml` | `7bc20531ee3c09333f67390d8257200a53f962f623e37057267cbb844c9e4739` |
| `lib/lucide_icons.dart` | `55221cefa989dabf0ba39dc90719e51ca57da2f7d5e9d3ed8b941a60d19b29e0` |
| `assets/lucide.ttf` | `c41d2f61cf58b5e948b09cc1a603892f9e4940f535152e48ab0950d614135dcd` |
| `LICENSE` | `e314b096fc1cfa025b5e43cc5774fadbaec8f5f4fd4f0c415fe17fbcc1410dd5` |

## Narrow local changes

- Keep the original regular `assets/lucide.ttf` and MIT license byte-for-byte.
- Retain all 4864 `IconData` constants whose font family is exactly
  `Lucide`, including directional variants. Preserve every constant name,
  code point, package, and `matchTextDirection` value.
- Omit constants and font declarations for `Lucide100` through `Lucide600`.
  The app uses none of these variants. Referencing one now fails at compile time.
- Omit embedded SVG documentation previews, the upstream icon gallery,
  development dependencies, and unused package files. These are source-only
  omissions, not additional claims of installed-size savings.
- Retain `@staticIconProvider`, the package name and import path so Flutter can
  subset the ordinary font without changing application imports or rendering.
