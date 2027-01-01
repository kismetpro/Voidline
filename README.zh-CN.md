<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>通过 Cloudflare® WARP® 连接整台设备，或只为一个应用设置代理。</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>下载最新版</strong></a> ·
  <a href="docs/INSTALLATION.md">安装指南</a> ·
  <a href="docs/CODE_SIGNING.md">签名验证</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · 简体中文 · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.ru.md">Русский</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>桌面与手机首页，流量为模拟数据</sub>
</p>

## 选择安装包

| 平台 | 最低系统要求 | [安装包](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Windows 手动安装选 EXE。Android 不确定处理器架构时，选通用版 APK。

> [!IMPORTANT]
> 安装前请对照 `release-manifest.json` 和[项目签名指纹](docs/CODE_SIGNING.md)核对 SHA-256 与签名。如有不符，请停止安装。Windows 可能提示未知发布者，macOS 版本未经 Apple 公证，Android 可能限制安装或更新。请保留系统安全防护。

## 第一次连接

1. 首次打开会直接进入首页。没有账号时，Voidline 会在后台自动注册免费 WARP 账号。请提前阅读 [Cloudflare 条款](https://www.cloudflare.com/application/terms/)和[隐私政策](https://www.cloudflare.com/application/privacypolicy/)。Android 的通知权限可选。
2. 在**设置 → 代理**选择接管范围。整机使用 TUN，单个应用可填写下方的 HTTP 或 SOCKS5 地址。macOS 使用 TUN 或系统代理前，先到**设置 → 通用**安装后台服务。
3. 回到首页点击**连接**。Android 会按需请求 VPN 权限。已有账号可以在账号管理中[导入配置](docs/CONFIG_IMPORT_EXPORT.md)。

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## 如何选择出口

默认由 WARP 选择出口。[指定地区](docs/WARP_EXIT_REGION.md)只在建立连接时借助临时服务器。[链式代理](docs/CHAIN_PROXY.md)会让流量持续经过选定的 VPN、Tor 或代理。直连规则命中的流量及其默认 DNS 查询走本地网络。

## 常用指南

| | |
| --- | --- |
| 切换配置 | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| 设置 DNS | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| 排查连接 | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| 参与开发 | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

本地代理默认仅监听回环地址。开放局域网访问前请配置认证。提交公开反馈时请移除凭据和原始日志。

---

<sub>Voidline 是独立的非官方客户端，与 Cloudflare, Inc. 无隶属关系。Cloudflare 和 WARP 商标归其所有。 [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
