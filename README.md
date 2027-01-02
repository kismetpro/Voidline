<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>Use Cloudflare® WARP® for your whole device or just one app.</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>Download</strong></a> ·
  <a href="docs/INSTALLATION.md">Installation</a> ·
  <a href="docs/CODE_SIGNING.md">Verify signatures</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  English · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.ru.md">Русский</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>Desktop and phone with simulated traffic</sub>
</p>

## Choose your package

| Platform | Minimum system | [Package](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Use the EXE for Windows. For Android, choose the universal APK if you’re unsure which CPU you have.

> [!IMPORTANT]
> Before installing, compare the SHA-256 digest and signer with `release-manifest.json` and the [project signing identities](docs/CODE_SIGNING.md). Stop on a mismatch. Windows may show an unknown publisher, macOS builds lack Apple notarization, and Android may restrict installation. Keep system protections enabled.

## First connection

1. On first launch, Home opens and Voidline automatically registers a free WARP account if the account is empty. Review [Cloudflare’s terms](https://www.cloudflare.com/application/terms/) and [privacy policy](https://www.cloudflare.com/application/privacypolicy/) before opening. Android notifications are optional.
2. Open **Settings → Proxy**. Choose TUN for the device or point one app at the HTTP or SOCKS5 listener. On macOS, install the background service under **Settings → General** for TUN or system proxy.
3. Select **Connect** on Home. Android requests VPN permission when needed. To use an existing account, open [account import](docs/CONFIG_IMPORT_EXPORT.md).

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## Choose where traffic exits

Default WARP lets Cloudflare pick the exit. A [region](docs/WARP_EXIT_REGION.md) uses a temporary helper during setup. A [chain proxy](docs/CHAIN_PROXY.md) keeps the chosen VPN, Tor or proxy in the traffic path. Direct rules and their default DNS use your local network.

## Common tasks

| | |
| --- | --- |
| Switch saved setups | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| Configure DNS | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| Troubleshoot | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| Contribute | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

Local proxies listen on loopback by default. Enabling LAN access can expose an unauthenticated listener. Keep credentials and raw logs out of public reports.

---

<sub>Independent, unofficial client. Cloudflare, Inc. owns the Cloudflare and WARP marks and has no affiliation with Voidline. [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
