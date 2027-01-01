<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>Cloudflare® WARP® を端末全体でも、特定のアプリだけでも。</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>最新版</strong></a> ·
  <a href="docs/INSTALLATION.md">インストール</a> ·
  <a href="docs/CODE_SIGNING.md">署名の確認</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · 日本語 · <a href="README.ko.md">한국어</a> · <a href="README.ru.md">Русский</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>デスクトップとスマートフォンの表示例</sub>
</p>

## パッケージを選ぶ

| 環境 | システム要件 | [形式](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Windows は EXE、Android の CPU が不明な場合は汎用 APK を選びます。

> [!IMPORTANT]
> `release-manifest.json` と[署名情報](docs/CODE_SIGNING.md)で SHA-256 と署名を照合してください。一致しない場合は中止してください。Windows は発行元不明と表示される場合があります。macOS 版は Apple 未公証で、Android ではインストールが制限される場合があります。保護機能は有効のままにしてください。

## 初めての接続

1. 初回起動時にホームが表示され、アカウントがなければ無料の WARP アカウントを自動登録します。事前に [Cloudflare の規約](https://www.cloudflare.com/application/terms/)と[プライバシーポリシー](https://www.cloudflare.com/application/privacypolicy/)をご確認ください。Android の通知は任意です。
2. 設定のプロキシ画面で端末全体には TUN を選びます。アプリ単位なら下記の HTTP または SOCKS5 を指定します。macOS の TUN とシステムプロキシには一般設定のバックグラウンドサービスが必要です。
3. ホームで接続します。Android の VPN 権限は必要なときに求められます。[設定のインポート](docs/CONFIG_IMPORT_EXPORT.md)も可能です。

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## 出口を選ぶ

通常は WARP が出口を選択します。[地域指定](docs/WARP_EXIT_REGION.md)は接続時だけ補助サーバーを利用し、[チェーンプロキシ](docs/CHAIN_PROXY.md)では通信が選択した VPN、Tor、プロキシを経由します。直接接続とその標準 DNS はローカル回線を使います。

## ガイド

| | |
| --- | --- |
| 設定の切り替え | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| DNS 設定 | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| 接続の診断 | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| 開発に参加 | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

初期状態のプロキシは端末内のみで動作します。LAN に公開する前に認証を設定し、認証情報やログ原本は公開しないでください。

---

<sub>Voidline は独立した非公式クライアントです。Cloudflare と WARP は Cloudflare, Inc. の商標です。 [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
