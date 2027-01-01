<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/voidline-readme-banner-dark.png">
    <img src="assets/branding/voidline-readme-banner.png" alt="Voidline — Unofficial client compatible with Cloudflare® WARP® services" width="100%">
  </picture>
</p>

<p align="center">
  English
  ·
  <a href="README.zh-CN.md">简体中文</a>
  ·
  <a href="README.zh-Hant.md">繁體中文</a>
  ·
  <a href="README.ja.md">日本語</a>
  ·
  <a href="README.ko.md">한국어</a>
  ·
  <a href="README.ru.md">Русский</a>
  ·
  <a href="README.fa.md">فارسی</a>
  ·
  <a href="README.tr.md">Türkçe</a>
</p>

<p align="center">
  An unofficial client compatible with Cloudflare® WARP® services for Windows, macOS, Linux and Android / Android TV,<br>
  with a native Flutter interface and a Rust MASQUE engine.
</p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases/latest"><img alt="Download the latest release" src="https://img.shields.io/github/v/release/kismetpro/Voidline?style=for-the-badge&label=Download&color=0056D2"></a>
</p>

<p align="center">
  <a href="https://github.com/kismetpro/Voidline/releases"><img alt="Total downloads" src="https://img.shields.io/github/downloads/kismetpro/Voidline/total?color=0056D2"></a>
  <img alt="Platforms: Windows, macOS, Linux, Android" src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20Android-555555">
  <a href="LICENSE.md"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-0056D2.svg"></a>
</p>

<p align="center">
  <sub>An independent project. Not affiliated with, sponsored by, or endorsed by Cloudflare, Inc.</sub>
</p>

<p align="center">
  <a href="#download">Download</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#choose-an-exit">Choose an exit</a> ·
  <a href="#privacy-and-security">Privacy</a> ·
  <a href="#documentation-and-development">Documentation</a>
</p>

<table>
  <tr>
    <td align="center" valign="top" width="75%">
      <img src="apps/voidline_gui/test/goldens/home_desktop_connected.png" alt="Connected desktop Home with upload and download charts" width="720">
    </td>
    <td align="center" valign="top" width="25%">
      <img src="apps/voidline_gui/test/goldens/home_phone_connected_tall.png" alt="Connected Home on a phone with the exit selector and traffic chart" width="240">
    </td>
  </tr>
</table>

<p align="center"><sub>Home on desktop and phone, rendered with sample data in the Flutter UI tests.</sub></p>

## Overview

- **Connect a device or an app.** Use the system VPN (TUN), a local HTTP proxy or SOCKS5. All three can share one WARP session. The Rust engine uses MASQUE over HTTP/3 with automatic HTTP/2 fallback.
- **[Choose an exit](#choose-an-exit).** Keep the default WARP exit, request a country or send traffic through a chain proxy.
- **Control routing and DNS.** Send domains or IP ranges through the tunnel, connect directly or block them. Enable ad blocking and configure DoH or DoT separately for WARP and direct queries.
- **Save a setup.** Switch accounts, endpoints and chain settings with [scenes](docs/SCENARIOS.md). Import [endpoint subscriptions](docs/ENDPOINT_SUBSCRIPTIONS.md) for Free, WARP+ or Zero Trust accounts and compare handshake times.
- **Check connection quality.** See traffic on Home and inspect latency, packet loss and 60-second trends in Network Quality. Deep checks ask for confirmation before sending requests.

### Changes in v0.0.4

- **Home** shows upload and download activity together. You can switch chain nodes, pick a regional helper and start an update from the same screen.
- **Disconnect** cancels queued attempts during startup. Android checks the final connection state if it misses the last notification.
- **New profiles** enable the HTTP proxy on loopback port `18643` alongside TUN where supported. The default MASQUE connection count is three.
- **Endpoint subscriptions** keep your edits when an older refresh finishes. Deleting a subscription stops its active latency test.
- **Linux** deb and RPM packages install a dedicated Voidline service. **Windows** retries settings saves when a file is briefly locked.

## Screens

<table>
  <tr>
    <td align="center" valign="top" width="25%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/voidline-gallery-scenes-dark.png">
        <img src="assets/screenshots/voidline-gallery-scenes.png" alt="Scenes in Profiles" width="200">
      </picture>
      <br><strong>Scenes</strong>
      <br><sub>Switch saved network setups</sub>
    </td>
    <td align="center" valign="top" width="25%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/voidline-gallery-chain-dark.png">
        <img src="assets/screenshots/voidline-gallery-chain.png" alt="Chain proxy with a WireGuard exit" width="200">
      </picture>
      <br><strong>Chain proxy</strong>
      <br><sub>OpenVPN, WireGuard and proxy exits</sub>
    </td>
    <td align="center" valign="top" width="25%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/voidline-gallery-routing-dark.png">
        <img src="assets/screenshots/voidline-gallery-routing.png" alt="Bypass settings with routing rules" width="200">
      </picture>
      <br><strong>Bypass settings</strong>
      <br><sub>Direct, block or proxy by rule</sub>
    </td>
    <td align="center" valign="top" width="25%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/voidline-gallery-quality-dark.png">
        <img src="assets/screenshots/voidline-gallery-quality.png" alt="Network quality page" width="200">
      </picture>
      <br><strong>Network quality</strong>
      <br><sub>Latency, loss and throughput</sub>
    </td>
  </tr>
</table>

## How it works

Apps reach Voidline through the VPN or proxies you turn on. Voidline carries their traffic to WARP over MASQUE, where it leaves directly or through an optional chain exit. Explicit direct rules send matching traffic through your current network instead.

```mermaid
flowchart LR
  apps["Apps and system traffic"]
  voidline(["Voidline"])
  warp["WARP"]
  chain["Optional chain exit<br/>OpenVPN · WireGuard<br/>Proton VPN · VPN Gate<br/>Tor · HTTP · SOCKS5"]
  local["Current network"]
  net(("Internet"))

  apps -->|"VPN/TUN<br/>SOCKS5 · HTTP"| voidline
  voidline -->|"MASQUE<br/>HTTP/3 · HTTP/2"| warp
  warp --> net
  warp -.-> chain -.-> net
  voidline -.->|"DIRECT rules"| local -.-> net

  classDef brand fill:#0056D2,stroke:#0056D2,color:#ffffff
  class voidline brand
```

## Download

This guide covers **v0.0.4**. Check the [latest published release](https://github.com/kismetpro/Voidline/releases/latest) for the available version, installers and verification files.

| Platform | Minimum system | Package |
| --- | --- | --- |
| Windows | Windows 10 2004, build 19041 | x64-v2 or ARM64 installer EXE |
| macOS | macOS 13 or later | DMGs for Apple Silicon (arm64) and Intel (x86_64) |
| Linux | Ubuntu 22.04+, Debian 12+, supported Fedora; systemd | amd64 or arm64 AppImage, deb or rpm |
| Android / Android TV | Android 8.0, API 26 | arm64-v8a, x86_64 or armeabi-v7a APK, or the universal APK |

Windows x64 requires a CPU supporting **x86-64-v2**; ARM64 Windows uses the native ARM64 package. When the Android ABI is unknown, use the larger universal APK, which contains all three ABIs. Each release also includes two Windows MSI files reserved for in-app updates; install Windows manually with the EXE.

> [!IMPORTANT]
> **Android and Android TV** APKs are distributed only through GitHub Releases. The v0.0.4 package and signing certificate are unregistered in Android Developer Console. Android may [restrict installation or updates](docs/INSTALLATION.md#android-and-android-tv) on some devices.
>
> **Download official packages only from [GitHub Releases](https://github.com/kismetpro/Voidline/releases).** Pull Request artifacts, local builds, and untagged binaries are not official.
>
> **Verify before installing.** Compare the package SHA-256 and signer fingerprint with `release-manifest.json`. Check the file digest on GitHub and `SHA256SUMS` when provided. On Linux, also verify the Ed25519 signature on the package manifest. Stop if any value differs.
>
> **Never bypass a warning.** Pre-1.0 Windows, macOS and Android packages use fixed, project-controlled self-signed certificates: Windows may show an unknown-publisher warning, macOS DMGs are not notarized by Apple, and Android packages are installed outside Google Play. Do not disable antivirus, Gatekeeper or the firewall, or import certificates from unofficial packages, to bypass a warning.

- Voidline v0.0.2 and v0.0.4 both use configuration schema 31. Back up your settings and credentials before upgrading. See [configuration compatibility](docs/INSTALLATION.md#configuration-compatibility-when-upgrading).
- **Linux:** RPM/deb installation enables `voidline-agent.service` once. Start TUN from your desktop account without entering a sudo password. Installing the AppImage service still requires administrator approval. This Linux package uses separate paths and credentials from the upstream client; see [migration and setup](docs/LINUX_DESKTOP.md#install-and-start). Credentials require an unlocked Secret Service keyring.
- **Updates** require confirmation before downloading and use the platform installer; there is no unattended installation.
- [Installation and removal](docs/INSTALLATION.md) covers upgrades, uninstall, recovery and Android developer verification; [Code signing](docs/CODE_SIGNING.md) lists the official identities.

## Quick start

1. Install a [verified official package](docs/INSTALLATION.md#verify-before-installing) and open Voidline.
2. Complete setup, then register a Consumer WARP® account or [import a compatible `config.json`](docs/CONFIG_IMPORT_EXPORT.md). You can add a WARP License Key during registration. If setup was interrupted, check for a saved account before trying again.
3. Open **Settings → Proxy & routing → Proxy**. For device traffic, enable **TUN** (**VPN** on Android). On macOS, install the background service first. For a single app, turn off TUN and enable the proxy that app supports.
4. Select **Connect** on **Home**. If you chose a local proxy, set the app's HTTP proxy to `127.0.0.1:18643` or its SOCKS5 proxy to `127.0.0.1:1080`. Use your own port if you changed it.

Android setup requests only optional notifications. VPN authorization is requested when connecting with VPN output and may disconnect another VPN; proxy-only connections do not request it. These switches take effect immediately; listener address and port edits require **Apply changes**.

| Connection option | When to use it |
| --- | --- |
| VPN/TUN | Route system traffic through the tunnel on Windows, macOS (with background service), Linux and Android, with your bypass and Android per-app rules. |
| SOCKS5 | Give compatible applications a local TCP/UDP proxy; remote DNS is the default. |
| HTTP proxy | Give compatible applications a local HTTP proxy, including HTTPS through CONNECT. |
| System proxy (Windows/Linux; macOS with background service) | Point Windows, GNOME/KDE/Cinnamon/DDE or macOS (when the background service is installed) proxy settings at Voidline's HTTP proxy; HTTP output must be enabled. |

SOCKS5 and the system proxy are off by default. Turning off every output keeps the WARP session open without routing app traffic through it. Accounts have separate credentials and share network settings. Only one account connects at a time.

### Choose an exit

Select the exit below the connection status on **Home** or press **Ctrl+L** (**⌘L** on macOS). A change while connected starts a new connection. While disconnected, Voidline saves the choice for your next connection.

| Choice | Who carries traffic after setup? | When to use it |
| --- | --- | --- |
| Default WARP | Cloudflare | Let WARP choose the exit automatically. |
| [WARP exit region](docs/WARP_EXIT_REGION.md) | Cloudflare | Request a country using a temporary setup server. The helper disconnects before app traffic starts. |
| [Chain proxy](docs/CHAIN_PROXY.md) | Cloudflare and the selected exit provider | Route traffic through a specific VPN, Tor exit or proxy for the session. |

Regional selection uses HTTP/3. Voidline checks the resulting country and retries with another helper if it differs. A requested country is not guaranteed. Explicit direct rules use your current network in all three modes.

## Features

### Performance and transport

- **Throughput:** the engine batches UDP sends and receives (`sendmmsg`/`recvmmsg`) on Android and Linux, uses UDP segmentation offload (`UDP_SEGMENT` on Linux/Android and `UDP_SEND_MSG_SIZE` on Windows), batches ready TUN/proxy uploads, requests larger [UDP send and receive buffers](docs/UDP_RECEIVE_BUFFER.md) on Windows and Android, and offers [selectable HTTP/3 congestion control](docs/congestion-control.md): Cubic by default, BBRv2, experimental BBRv3 and Reno.
- **Automatic transport:** HTTP/3 with HTTP/2 fallback. IPv4 and IPv6 connection attempts help find a reachable endpoint, and supported H3 network changes can migrate the connection. See [path behavior](docs/h3-path-infrastructure.md).
- **[Experimental L4 mode](docs/L4_PROXY.md)** (opt-in) proxies TCP over HTTP/3. Without an OpenVPN TCP chain, it does not forward ordinary UDP, so applications that need UDP may not work. Auto does not select L4.

### Scenes and accounts

- **[Local connection scenes](docs/SCENARIOS.md)** in **Settings → Profiles** save account binding, chain proxy, endpoints, endpoint IP preference and transport. Review changes before use and restore the latest switch; the TUN/VPN and proxy switches, routing and DNS stay global. Saving a scene does not change the running connection, and saved and applied states remain distinct. Accounts are under **Manage accounts → Accounts**.

- **config.json import and export:** move Consumer WARP® and experimental Zero Trust accounts to and from the same `config.json` that compatible WARP clients read and write. Import adds an account or repairs a missing or invalid one without replacing working login information: Consumer imports save non-default file endpoints as an unselected scene bound to that account instead of overwriting shared endpoints, while Zero Trust imports apply the account's registered endpoints. Export asks for confirmation first and writes credentials as plain text. See [config.json import and export](docs/CONFIG_IMPORT_EXPORT.md).

### Chain proxy

- Open the **Chain proxy** destination to leave WARP through **OpenVPN**, **WireGuard**, [**WARP via WireGuard**](docs/WARP_WIREGUARD.md), [**Proton VPN**](docs/PROTON_VPN.md), **VPN Gate**, **Tor**, **HTTP** or **SOCKS5**. Import a VPN configuration or add a proxy server, then select one; live selections save and apply immediately. Off by default; see the [chain proxy guide](docs/CHAIN_PROXY.md).
- Choose a country in [**VPN Gate**](docs/VPN_GATE.md) to connect automatically. If a server fails, Voidline tries another IP in the same country. The official API backs up the mirror directory.
- VPN, SOCKS5 and HTTP share the exit; explicit direct rules still apply.
- Native Proton VPN supports WireGuard UDP exits (account sign-in, TOTP 2FA, and guest setup with human verification on Windows, Linux and Android; macOS supports account sign-in without guest setup or the embedded verification browser). See the [Proton VPN guide](docs/PROTON_VPN.md).

### Routing, blocking and DNS

- Full-tunnel VPN, tunneled DNS, Kill Switch, LAN access and [DIRECT/REJECT/PROXY routing rules with Ads](docs/ROUTING.md). Custom domains and CIDRs support more-specific exceptions; conflicts are checked before saving.
- Custom routing-rule edits apply to new flows during a stable connection without reconnecting. Existing TCP/CONNECT streams and active UDP targets retain their paths; check the apply result for pending or failed changes.
- Ads rules are prepared automatically when enabled and applied, checked every seven days while the app runs, and take effect on new requests without reconnecting. **Rule details** provides status, source and manual updates.
- Optional country-based direct routing downloads the selected countries' GeoIP data and the global GeoSite catalog separately. Voidline uses domain rules when the name is visible, otherwise IP rules; unknown destinations stay in the tunnel.
- Custom [WARP exit DNS](docs/WARP_DNS.md): open **Settings → Advanced network settings → WARP DNS**, choose Plain DNS, DoH or DoT, and select **Apply changes**. Changing DNS reconnects an established session; the final chain exit keeps its own DNS policy.

### Diagnostics

- Local [network diagnostics](docs/network-doctor.md) and a **Network Quality** page showing latency, packet-loss readings and availability, queues and 60-second trends. Standard checks read local state; Deep checks send test requests only after confirmation.

### Desktop and Android

- **Desktop (Windows, Linux, macOS):** Windows provides a tray with a status badge and TUN/system-proxy switches, background notifications (for reconnects lasting over 5 seconds, connection errors, and recovery after an announced interruption), single-instance activation, start on boot, close-to-tray, remembered window geometry, and shortcuts (**Ctrl+1–3** for pages, **Ctrl+S** to apply changes, **F5** to refresh VPN Gate or diagnostics; see [tray and keyboard controls](docs/INSTALLATION.md#tray-and-keyboard-controls)). Linux supports GNOME/KDE/Cinnamon/DDE integration and a systemd background service; macOS preserves window geometry and uses the native menu bar.
- **Android:** Quick Settings tile, launcher shortcuts, boot recovery and TV navigation.
- **Android per-app proxy** applies to the whole app, across accounts. Choose **All apps use the VPN**, **Proxy only selected apps** (newly installed apps must be selected) or **Bypass selected apps** (the selected apps connect directly without Voidline's DNS, Ads or routing rules; all other apps, including new ones, use the VPN). Each mode keeps its own app list. With Android **Block connections without VPN**, apps outside the VPN are blocked instead of bypassing the tunnel.
- [Windows per-app proxy](docs/DESKTOP_PER_APP.md) lets you allow specific desktop programs to connect directly for the current VPN session. Unlisted programs stay in the tunnel. Direct access can expose your regular public IP even with Kill Switch on. A dual-stack CONNECT-IP tunnel, tunnel DNS, Kill Switch and active Windows route policies for both IP versions are required. Saving a list leaves routing unchanged.
- **Everywhere:** twenty-one languages, with light and dark themes.

## Privacy and security

- **Verified server.** Voidline requires the WARP server's public key to match the registered key. There is no option to skip this check.
- **Protected credentials.** Credentials stay in Windows Credential Manager, macOS Keychain, the Linux Secret Service keyring or Android Keystore. Windows, Linux and macOS (when the optional background Agent is installed) use a separate Agent for privileged network operations; Android runs the VPN in a dedicated process.
- **Local proxies.** Proxies listen on loopback by default. SOCKS5 and HTTP support optional username/password authentication; without configured credentials they require no authentication. Proxy-only mode does not provide a system-wide VPN Kill Switch.
- **No analytics.** Diagnostics are generated locally and redacted. There is no usage analytics or automatic upload, and quality history stays in memory. Logs default to INFO and are limited to 7 days or 20 MiB. Do not post credentials or raw diagnostic bundles in public Issues; report vulnerabilities through [SECURITY.md](SECURITY.md).

### Limits

- Android's in-app Kill Switch cannot protect traffic after the VPN process dies. VPN Gate terminal failures also end the connection. To keep apps blocked after the VPN ends, enable both system **Always-on VPN** and **Block connections without VPN**. See [Android setup](docs/INSTALLATION.md#android-and-android-tv).
- Voidline does not combine several paths for extra bandwidth. Some quality readings, including HTTP/2 packet loss and PMTU, are unavailable. Local diagnostics cannot detect traffic leaks.

### DNS privacy

- **Direct rules use your current network's DNS by default.** Country-based and custom-domain direct rules use **Current network DNS**: matching domain queries go to the DNS servers on your current network, outside the VPN. You can instead choose **DoH** with a full HTTPS URL or **DoT** with a server name and port. New drafts prefill Cloudflare; saved custom settings are preserved. That resolver receives the queries; connection failures do not switch them to plaintext DNS. See [configuration steps and examples](docs/encrypted-direct-dns.md).
- **Other remote VPN queries** use the WARP tunnel or the selected final chain exit. HTTP/SOCKS5 chain DNS defaults to verified Cloudflare® DoH through that proxy; custom or non-default inherited DNS retains TCP DNS. With these exits, application-selected UDP/53 queries use TCP to that resolver, with no physical DNS fallback. See the [chain DNS choices](docs/CHAIN_PROXY.md#http-and-socks5-exits--http-与-socks5-出口).
- **Apps that use their own encrypted DNS** hide domain names from Voidline, so direct routing uses IP rules.
- Rule downloads also respect Android Lockdown and any remaining Windows Kill Switch while disconnected.

### Experimental and unsupported

[Zero Trust enrollment](docs/ZERO_TRUST_EXPERIMENTAL.md) is experimental. It uses
an organization identity for the MASQUE Internet tunnel and does not provide full
Cloudflare One™ Client compatibility. iOS, store distribution and a public CLI
are outside this release's scope.

In Advanced network settings, Zero Trust accounts can opt into private CIDRs and per-domain DNS for outbound access. Incoming WARP-to-WARP connections are off by default. Enable them separately on each receiving device for the selected Zero Trust account.

On desktop, open **Settings → Proxy & routing → [Cloudflare Tunnel](docs/CLOUDFLARE_TUNNEL.md)** to share a private network or website. Choose **Download signed connector** or **Import signed connector** with a signed `.utb` file for your exact app version, operating system and CPU. Repeat after updating Voidline. Sharing is off by default and stops when you quit.

### macOS

Official macOS packages (Apple Silicon `arm64` and Intel `x86_64` DMGs on macOS 13 and later) are published on [GitHub Releases](https://github.com/kismetpro/Voidline/releases) with project self-signing (not notarized by Apple).

- **System-wide TUN/VPN and system proxy:** install the macOS background service during first-run setup or in **Settings** to enable system-wide TUN/VPN (with PF protection and DNS/route recovery) and system proxy. Local HTTP and SOCKS5 proxies work out of the box without installing the background service.
- **Single Keychain approval:** accounts and shared secrets are sealed under one Keychain vault key, so app updates ask for approval once instead of per item.
- **Proton VPN:** account sign-in, authenticator codes and saved-account management are supported, while guest registration and the embedded verification browser are not included on macOS; import a Proton WireGuard configuration if browser verification is required.
- **Feature status:** see the [macOS feature matrix](docs/MACOS_WINDOWS_PARITY.md), [installation guide](docs/INSTALLATION.md#choose-a-package) and [macOS test checklist](docs/MACOS_QA_CHECKLIST.md) for platform details and live-test notes.

## Default network settings

| Setting | Default |
| --- | --- |
| Consumer endpoint selection | Automatic selection; existing configurations retain Custom |
| Saved custom endpoint IPv4 | `162.159.198.2` |
| Saved custom endpoint IPv6 | `2606:4700:103::2` |
| Port / SNI | `443` / `speed.cloudflare.com` |
| Transport | Auto: HTTP/3, then HTTP/2 |
| HTTP/3 congestion control | `cubic`; BBRv2, experimental BBRv3, and `reno` are selectable |
| MASQUE multiplexed connections | `3`; manually configurable from `1` to `8` for HTTP/2 and HTTP/3 / L4 |
| QUIC UDP socket buffers | [2 MiB target](docs/UDP_RECEIVE_BUFFER.md) for receive and send on Windows/Android for H3 and L4; actual capacity is OS-dependent |
| TUN MTU | `1280` |
| Fallback DNS | `1.1.1.1`, `2606:4700:4700::1111` |
| SOCKS5 | `127.0.0.1:1080`, `[::1]:1080` |
| HTTP proxy | `127.0.0.1:18643`, `[::1]:18643` |

<details>
<summary><strong>How proxy, endpoint and congestion-control changes apply</strong></summary>

<br>

Proxy address and port edits are drafts until applied. Proxy DNS uses the current exit by default: configure [WARP DNS](docs/WARP_DNS.md) in Advanced settings or the final DNS in the chain configuration. The Proxy page has no DNS settings; a proxy DNS choice saved by an older version keeps working.

Advanced settings reset loads defaults into the draft; it does not apply them immediately.

In **Advanced network settings → MASQUE multiplexed connections**, enter **1–8** (default **3**), then **Apply changes**. A changed count reconnects the session. Separate flows use different MASQUE connections; each flow stays on one connection. The setting applies to HTTP/2/HTTP/3 CONNECT-IP and L4 (HTTP/3 TCP CONNECT). See [connection behavior](docs/NETWORK_SETTINGS.md#parallel-masque-connections).

In Advanced network settings, Automatic selection races eligible account endpoints; Custom keeps manual addresses. Port and SNI remain editable. See [automatic endpoints](docs/NETWORK_SETTINGS.md#automatic-endpoints--自动选择端点).

Zero Trust endpoint addresses start with registered values. In Advanced network settings, choose **Edit Zero Trust endpoints**, read the red fullscreen warning and acknowledge the risks and your authorization before editing IPv4/IPv6; then **Apply changes**. Reset stages the registered addresses; signing in again restores them and removes custom addresses. Home keeps a risk notice visible while the selected account has custom Zero Trust addresses or a running ZT session still uses them; the notice cannot be dismissed.

Congestion-control changes are saved for the next manual connection or retry, not applied to the current session or its automatic reconnections. HTTP/2 uses system TCP. See [HTTP/3 congestion control](docs/congestion-control.md).

</details>

## Documentation and development

| Need | Read |
| --- | --- |
| Install, update, uninstall, or recover | [Installation](docs/INSTALLATION.md) |
| Native Proton guest/account setup | [Proton VPN guide and current limits](docs/PROTON_VPN.md) |
| Understand local quality checks | [Network Doctor](docs/network-doctor.md) |
| Build and test changes safely | [Contributing](CONTRIBUTING.md) |
| Use Codex or Claude Code on this repository | [Voidline App developer skills](plugins/voidline-app/README.md) |
| Understand implementation and verification status | [Implementation](docs/IMPLEMENTATION.md) |
| Maintain an official release | [Release process](docs/RELEASE.md) |

Edit source and use Git locally. Run dependency resolution, formatting, tests and builds on [GitHub Actions](docs/DEV_WORKFLOW.md). Use the designated isolated environments for package installation and VPN lifecycle tests. [`.env.example`](.env.example) lists the signing variables. Keep `.env` private and configure release credentials through [GitHub Secrets](docs/RELEASE.md#signing-inputs).

## Upstream and license

Voidline’s own code is released under the [MIT License](LICENSE.md). Upstream Usque code retains its [MIT notice](UPSTREAM_LICENSE.md). Third-party components keep their own licenses. The optional [chain proxy](docs/CHAIN_PROXY.md) embeds OpenVPN 3 Core under MPL-2.0 and Mbed TLS under Apache-2.0. Corresponding source, reviewed patches and license texts are included in `third_party`; the application exposes the notices from its VPN Gate page. WireGuard uses BoringTun 0.7.1 (BSD-3-Clause), and local SVG icons use flutter_svg 2.5.1 (MIT); their notices are in the app's license registry.

The independent Proton SRP implementation references Proton go-srp (MIT); its [copyright and full license](apps/voidline_gui/assets/licenses/proton-srp.txt) are retained in source, test vectors and the app license registry.

---

<sub>Voidline is an independent project. It is not affiliated with, sponsored by, or endorsed by Cloudflare, Inc. Use of consumer WARP services remains subject to Cloudflare's terms and privacy policy. Cloudflare, WARP and Cloudflare One are trademarks and/or registered trademarks of Cloudflare, Inc. in the United States and other jurisdictions.</sub>
