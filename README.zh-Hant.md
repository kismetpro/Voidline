<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>透過 Cloudflare® WARP® 連接整部裝置，或只為單一應用程式設定代理。</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>下載最新版</strong></a> ·
  <a href="docs/INSTALLATION.md">安裝指南</a> ·
  <a href="docs/CODE_SIGNING.md">驗證簽章</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · 繁體中文 · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.ru.md">Русский</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>桌面與手機首頁，流量為模擬資料</sub>
</p>

## 選擇安裝套件

| 平台 | 最低系統需求 | [安裝套件](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Windows 手動安裝請選 EXE。Android 若不確定處理器架構，請選通用版 APK。

> [!IMPORTANT]
> 安裝前，請對照 `release-manifest.json` 與[專案簽章指紋](docs/CODE_SIGNING.md)核對 SHA-256 和簽章。若有差異請停止安裝。Windows 可能顯示未知發行者，macOS 版本未經 Apple 公證，Android 可能限制安裝或更新。請保留系統安全防護。

## 首次連線

1. 首次開啟會直接進入首頁。沒有帳號時，Voidline 會在背景自動註冊免費 WARP 帳號。請先閱讀 [Cloudflare 條款](https://www.cloudflare.com/application/terms/)和[隱私權政策](https://www.cloudflare.com/application/privacypolicy/)。Android 通知權限可自行決定。
2. 在**設定 → 代理**選擇 TUN 或為單一程式填入下方的 HTTP 或 SOCKS5 位址。macOS 使用 TUN 或系統代理前，請先到**設定 → 一般**安裝背景服務。
3. 在首頁點選**連線**。Android 會視需要請求 VPN 權限。已有帳號可[匯入設定檔](docs/CONFIG_IMPORT_EXPORT.md)。

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## 選擇出口

預設由 WARP 選擇出口。[指定地區](docs/WARP_EXIT_REGION.md)只在建立連線時使用臨時伺服器。[鏈式代理](docs/CHAIN_PROXY.md)會讓流量持續經過選定的 VPN、Tor 或代理。直連規則及其預設 DNS 使用本機網路。

## 常用指南

| | |
| --- | --- |
| 切換設定 | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| 設定 DNS | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| 連線診斷 | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| 參與開發 | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

本機代理預設只監聽回環位址。開放區域網路存取前請設定驗證。回報問題時請移除憑證和原始記錄。

---

<sub>Voidline 是獨立的非官方用戶端，與 Cloudflare, Inc. 無隸屬關係。Cloudflare 和 WARP 商標歸其所有。 [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
