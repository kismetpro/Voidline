<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>Cloudflare® WARP®를 기기 전체 또는 원하는 앱 하나에 연결하세요.</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>최신 버전</strong></a> ·
  <a href="docs/INSTALLATION.md">설치 안내</a> ·
  <a href="docs/CODE_SIGNING.md">서명 확인</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · 한국어 · <a href="README.ru.md">Русский</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>데스크톱과 휴대폰의 예시 화면</sub>
</p>

## 설치 파일 선택

| 플랫폼 | 최소 요구 사항 | [파일](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Windows는 EXE를, Android의 CPU를 모르면 범용 APK를 선택하세요.

> [!IMPORTANT]
> 설치 전에 `release-manifest.json`과 [서명 정보](docs/CODE_SIGNING.md)에서 SHA-256과 서명을 확인하세요. 값이 다르면 설치를 중단하세요. Windows는 게시자 경고가 표시될 수 있고 macOS 버전은 Apple 공증을 받지 않았으며 Android는 설치를 제한할 수 있습니다. 보안 기능을 켜 두세요.

## 첫 연결

1. 처음 실행하면 홈이 열리고 계정이 없을 때 무료 WARP 계정이 자동 등록됩니다. 미리 [Cloudflare 약관](https://www.cloudflare.com/application/terms/)과 [개인정보 처리방침](https://www.cloudflare.com/application/privacypolicy/)을 확인하세요. Android 알림 권한은 선택 사항입니다.
2. 설정의 프록시에서 기기 전체에 TUN을 켜거나 앱에 아래 HTTP 또는 SOCKS5 주소를 입력하세요. macOS의 TUN과 시스템 프록시는 일반 설정에서 백그라운드 서비스를 먼저 설치하세요.
3. 홈에서 연결을 누르세요. Android는 필요한 경우 VPN 권한을 요청합니다. [설정 가져오기](docs/CONFIG_IMPORT_EXPORT.md)도 가능합니다.

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## 출구 선택

기본 출구는 WARP가 선택합니다. [지역 지정](docs/WARP_EXIT_REGION.md)은 연결할 때만 보조 서버를 사용합니다. [체인 프록시](docs/CHAIN_PROXY.md)는 선택한 VPN, Tor 또는 프록시로 트래픽을 전송합니다. 직접 연결과 해당 기본 DNS는 로컬 네트워크를 사용합니다.

## 사용 안내

| | |
| --- | --- |
| 설정 전환 | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| DNS 설정 | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| 연결 진단 | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| 개발 참여 | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

프록시는 기본적으로 기기 안에서만 접근할 수 있습니다. LAN에 열기 전에 인증을 설정하고 자격 증명이나 원본 로그를 공개하지 마세요.

---

<sub>Voidline은 독립적인 비공식 클라이언트입니다. Cloudflare와 WARP는 Cloudflare, Inc.의 상표입니다. [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
