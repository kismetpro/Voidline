<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>Cloudflare® WARP® bağlantısını tüm cihazda veya tek bir uygulamada kullanın.</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>İndir</strong></a> ·
  <a href="docs/INSTALLATION.md">Kurulum</a> ·
  <a href="docs/CODE_SIGNING.md">İmza doğrulama</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.ru.md">Русский</a> · Türkçe · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>Bilgisayar ve telefonda örnek veriler</sub>
</p>

## Paket seçimi

| Platform | En düşük sürüm | [Paket](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Windows için EXE dosyasını seçin. Android işlemci türünü bilmiyorsanız evrensel APK’yı indirin.

> [!IMPORTANT]
> Kurulumdan önce SHA-256 ve imzayı `release-manifest.json` ve [proje bilgileri](docs/CODE_SIGNING.md) ile karşılaştırın. Eşleşmiyorsa durun. Windows yayıncı uyarısı gösterebilir. macOS sürümü Apple noter onaylı değildir. Android kurulumu kısıtlayabilir. Sistem korumalarını açık tutun.

## İlk bağlantı

1. İlk açılışta ana ekran görüntülenir. Hesap yoksa Voidline otomatik olarak ücretsiz bir WARP hesabı açar. Önce [Cloudflare koşullarını](https://www.cloudflare.com/application/terms/) ve [gizlilik politikasını](https://www.cloudflare.com/application/privacypolicy/) okuyun. Android bildirimleri isteğe bağlıdır.
2. Proxy ayarlarında cihaz için TUN’u seçin veya uygulamaya aşağıdaki HTTP ya da SOCKS5 adresini girin. macOS’ta TUN ve sistem proxy’si için genel ayarlardan arka plan hizmetini kurun.
3. Ana ekrandan bağlanın. Android gerektiğinde VPN izni ister. [Yapılandırma aktarımı](docs/CONFIG_IMPORT_EXPORT.md) da desteklenir.

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## Çıkış seçimi

Çıkışı varsayılan olarak WARP seçer. [Bölge seçiminde](docs/WARP_EXIT_REGION.md) yardımcı sunucu yalnızca kurulumda kullanılır. [Zincir proxy](docs/CHAIN_PROXY.md) trafiği seçilen VPN, Tor veya proxy üzerinden geçirir. Doğrudan bağlantılar ve varsayılan DNS sorguları yerel ağı kullanır.

## Kılavuzlar

| | |
| --- | --- |
| Ayar değiştirme | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| DNS ayarları | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| Tanılama | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| Katkı | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

Proxy varsayılan olarak yalnızca cihazdan erişilebilir. LAN erişiminden önce kimlik doğrulamayı ayarlayın. Giriş bilgilerini ve ham günlükleri paylaşmayın.

---

<sub>Voidline bağımsız, resmî olmayan bir istemcidir. Cloudflare ve WARP, Cloudflare, Inc. markalarıdır. [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
