<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" width="480" alt="Voidline">
  </picture>
</p>

<p align="center"><strong>Подключите к Cloudflare® WARP® всё устройство или одно приложение.</strong></p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><strong>Скачать</strong></a> ·
  <a href="docs/INSTALLATION.md">Установка</a> ·
  <a href="docs/CODE_SIGNING.md">Проверка подписи</a> ·
  <a href="https://t.me/Voidline_Official">Telegram</a>
</p>

<p align="center"><sub>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · Русский · <a href="README.tr.md">Türkçe</a> · <a href="README.fa.md">فارسی</a>
</sub></p>

<p align="center">
  <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" width="72%" alt="Voidline Desktop">
  <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" width="23%" alt="Voidline Android">
  <br><sub>Главный экран на компьютере и телефоне, тестовые данные</sub>
</p>

## Выбор пакета

| Платформа | Минимальные требования | [Формат](https://github.com/kismetpro/Voidline/releases/latest) |
| --- | --- | --- |
| Windows | Windows 10 2004+ | EXE · x64-v2 / ARM64 |
| macOS | macOS 13+ | DMG · Apple Silicon / Intel |
| [Linux](docs/LINUX_DESKTOP.md) | Ubuntu 22.04+ / Debian 12+ / Fedora · systemd | deb / rpm / AppImage · amd64 / arm64 |
| [Android / TV](docs/INSTALLATION.md#android-and-android-tv) | Android 8.0+ | APK · ARM64 / ARMv7 / x86_64 / Universal |

Для Windows выберите EXE. Если архитектура Android неизвестна, скачайте универсальный APK.

> [!IMPORTANT]
> Сверьте SHA-256 и подпись с `release-manifest.json` и [данными проекта](docs/CODE_SIGNING.md). При несовпадении остановитесь. Windows может показать неизвестного издателя, сборки macOS не прошли нотариальное заверение Apple, а Android может ограничить установку. Оставьте защиту системы включённой.

## Первое подключение

1. Откроется главный экран. При отсутствии аккаунта Voidline автоматически зарегистрирует бесплатный аккаунт WARP. Заранее прочитайте [условия Cloudflare](https://www.cloudflare.com/application/terms/) и [политику конфиденциальности](https://www.cloudflare.com/application/privacypolicy/). Уведомления Android необязательны.
2. В настройках прокси выберите TUN для всего устройства или укажите в приложении адрес HTTP либо SOCKS5 ниже. На macOS для TUN и системного прокси сначала установите фоновую службу в общих настройках.
3. На главном экране нажмите «Подключить». Android запросит доступ к VPN при необходимости. Доступен [импорт конфигурации](docs/CONFIG_IMPORT_EXPORT.md).

| HTTP | SOCKS5 | MASQUE |
| --- | --- | --- |
| `127.0.0.1:18643` | `127.0.0.1:1080` | HTTP/3 → HTTP/2 |

## Выход в интернет

По умолчанию выход выбирает WARP. При [выборе региона](docs/WARP_EXIT_REGION.md) вспомогательный сервер нужен только при подключении. В [цепочке прокси](docs/CHAIN_PROXY.md) трафик проходит через выбранный VPN, Tor или прокси. Прямые соединения и их стандартный DNS используют местную сеть.

## Руководства

| | |
| --- | --- |
| Смена настроек | [Scenes](docs/SCENARIOS.md) · [Endpoints](docs/ENDPOINT_SUBSCRIPTIONS.md) · [Zero Trust (experimental)](docs/ZERO_TRUST_EXPERIMENTAL.md) |
| Настройка DNS | [WARP DNS](docs/WARP_DNS.md) · [Direct DNS](docs/encrypted-direct-dns.md) |
| Диагностика | [Network Doctor](docs/network-doctor.md) · [Linux](docs/LINUX_DESKTOP.md) · [macOS](docs/MACOS_WINDOWS_PARITY.md) · [Android](docs/INSTALLATION.md#android-and-android-tv) |
| Разработка | [Rust + Flutter](CONTRIBUTING.md) · [GitHub Actions](docs/DEV_WORKFLOW.md) · [Security](SECURITY.md) · [Releases](docs/RELEASE.md) |

По умолчанию прокси доступен только локально. Перед открытием доступа из сети настройте аутентификацию. Не публикуйте учётные данные и исходные журналы.

---

<sub>Voidline — независимый неофициальный клиент. Cloudflare и WARP — товарные знаки Cloudflare, Inc. [MIT](LICENSE.md) · [Usque](UPSTREAM_LICENSE.md) · [Third-party licenses](https://github.com/kismetpro/Voidline/tree/main/third_party) · [Proton SRP](apps/voidline_gui/assets/licenses/proton-srp.txt)</sub>
