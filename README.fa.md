<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>از Cloudflare® WARP® برای کل دستگاه یا فقط یک برنامه استفاده کنید.</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>دریافت</strong></a> ·
  <a href="docs/INSTALLATION.md">نصب</a> ·
  <a href="docs/CODE_SIGNING.md">بررسی امضا</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.ru.md">Русский</a> · <a href="README.tr.md">Türkçe</a> · فارسی
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>نمای رایانه و تلفن با داده‌های نمونه</sub>
</p>

## انتخاب بسته

| سکو | حداقل سیستم | [بسته](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

در ویندوز EXE را انتخاب کنید. اگر معماری پردازندهٔ اندروید را نمی‌دانید، APK عمومی را بگیرید.

> [!IMPORTANT]
> پیش از نصب، SHA-256 و امضا را با `release-manifest.json` و [امضاهای پروژه](docs/CODE_SIGNING.md) بسنجید. در صورت تفاوت ادامه ندهید. ویندوز ممکن است ناشر را نشناسد، نسخهٔ macOS تأیید محضری اپل را ندارد و اندروید ممکن است نصب را محدود کند. محافظت سیستم را فعال نگه دارید.

## نخستین اتصال

1. در نخستین اجرا صفحهٔ اصلی باز می‌شود و اگر حسابی وجود نداشته باشد، Voidline خودکار یک حساب رایگان WARP می‌سازد. ابتدا [شرایط Cloudflare](https://www.cloudflare.com/application/terms/) و [سیاست حریم خصوصی](https://www.cloudflare.com/application/privacypolicy/) را بخوانید. اعلان‌های اندروید اختیاری‌اند.
2. در تنظیمات پراکسی برای کل دستگاه TUN را فعال کنید یا نشانی HTTP یا SOCKS5 زیر را در برنامه وارد کنید. در macOS برای TUN یا پراکسی سیستم، سرویس پس‌زمینه را از تنظیمات عمومی نصب کنید.
3. از صفحهٔ اصلی متصل شوید. اندروید در صورت نیاز مجوز VPN می‌خواهد. امکان [وارد کردن پیکربندی](docs/CONFIG_IMPORT_EXPORT.md) هم وجود دارد.

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## انتخاب خروجی

به‌طور پیش‌فرض WARP خروجی را انتخاب می‌کند. [انتخاب منطقه](docs/WARP_EXIT_REGION.md) فقط هنگام برقراری اتصال از سرور کمکی استفاده می‌کند. [پراکسی زنجیره‌ای](docs/CHAIN_PROXY.md) ترافیک را از VPN، تور یا پراکسی انتخابی عبور می‌دهد. اتصال مستقیم و DNS پیش‌فرض آن از شبکهٔ محلی استفاده می‌کنند.

## راهنماها

| | |
| --- | --- |
| تغییر تنظیمات | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| تنظیم DNS | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| عیب‌یابی | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| مشارکت | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

پراکسی به‌طور پیش‌فرض فقط از خود دستگاه در دسترس است. پیش از دسترسی از شبکهٔ محلی، احراز هویت را فعال کنید. اطلاعات ورود یا گزارش خام را منتشر نکنید.

---

<sub>Voidline کارخواهی مستقل و غیررسمی است. Cloudflare و WARP نشان‌های تجاری Cloudflare, Inc. هستند. [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
