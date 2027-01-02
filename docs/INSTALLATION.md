# Installation and removal

Download packages from this repository's
[GitHub Releases page](https://github.com/kismetpro/Voidline/releases).

## Version scope

These instructions cover Voidline. Use the notes and filenames from the release
you downloaded. The v0.0.2 release includes Windows, Linux, macOS and Android
packages. Voidline v0.0.6 uses the same configuration schema.

### Configuration compatibility when upgrading

Voidline v0.0.2, v0.0.4 and v0.0.6 use schema 31, including connection scenes,
endpoint subscriptions and the VPN Gate country selection. An upgrade between
these versions keeps the schema version. The upstream client's version numbers
follow a separate release sequence.

When opening an older, supported configuration, Voidline saves migrations on
first launch. Earlier clients may refuse the new format. Windows installers
reject downgrades. Keep the recovery journal with the installation it belongs to.

If you may need to go back to an older version, back up the old installation
and user data, including the platform-protected credentials, before upgrading,
and ask the maintainer for restore steps for your device. A copied configuration
file, diagnostic export or config.json export is not a complete backup. Do not
edit `schema_version` or delete recovery records to make an older version start.
If an upgrade fails, keep your data and recovery records and install a newer
official fix.

## First launch

Before opening Voidline, read the [Cloudflare application terms](https://www.cloudflare.com/application/terms/)
and [personal WARP privacy policy](https://www.cloudflare.com/application/privacypolicy/).
On first visible launch, Voidline opens Home and checks for a saved identity.
For an empty account it automatically requests free registration from Cloudflare,
including the terms timestamp. A pending request is checked before another attempt.
Use **Settings → Cloudflare terms** to review the documents again.
Use **Settings → General** to manage background services or clear local data.

## Choose a package

| Platform | Requirements | Package |
| --- | --- | --- |
| Windows x64 | Windows 10 2004, build 19041 or later; x86-64-v2 CPU | x64-v2 EXE |
| Windows ARM64 | Windows 10 2004, build 19041 or later, native ARM64 | ARM64 EXE |
| macOS | macOS 13 or later | Separate arm64 and x86_64 DMGs |
| Linux | Ubuntu 22.04+, Debian 12+, supported Fedora; systemd | amd64/arm64 AppImage, deb or rpm; see [Linux desktop](LINUX_DESKTOP.md) |
| Android / Android TV | Android 8.0, API 26 or later | APK matching the device's CPU architecture |
| Android / Android TV, architecture unknown | Android 8.0, API 26 or later | Larger universal APK containing all three architectures |

The macOS app supports local HTTP and SOCKS5 proxies out of the box. For
system-wide TUN/VPN and system proxy, install the bundled macOS background
service in **Settings → General**.
Open **Apple menu → About This Mac** to choose the arm64 DMG for an Apple
Silicon chip or the x86_64 DMG for an Intel processor. Verify the project's
self-signature and check GitHub provenance for tag builds. The DMGs use the project
signing identity, not Apple notarization; macOS may require an explicit open
confirmation. See
[macOS signature verification](CODE_SIGNING.md#configure-and-verify-macos-release-signing)
and [macOS TUN Agent](MACOS_TUN_AGENT.md).

### Package names (v0.0.2 examples)

- `voidline-v0.0.2-windows-x64-v2.exe`
- `voidline-v0.0.2-windows-arm64.exe`
- `voidline-v0.0.2-macos-arm64.dmg`
- `voidline-v0.0.2-macos-x86_64.dmg`
- `voidline-v0.0.2-android-arm64-v8a.apk`
- `voidline-v0.0.2-android-x86_64.apk`
- `voidline-v0.0.2-android-armeabi-v7a.apk`
- `voidline-v0.0.2-android-universal.apk`

The release also includes `voidline-v0.0.2-windows-x64-v2.msi` and
`voidline-v0.0.2-windows-arm64.msi` for Voidline's in-app update flow. Use the EXE for
manual Windows installation. Linux AppImage/deb/rpm packages for amd64/arm64
use the same version; the six filenames are listed in [Linux desktop](LINUX_DESKTOP.md#choose-and-verify-a-package).

Use packages attached to the official release. The tag workflow also publishes
checksums and SPDX software bills of materials for the packages it builds.

## Verify before installing

Download the package and `release-manifest.json` from the same release. Check
that the manifest's `tag` and `commit` match the published tag and its commit.
Use the exact filename and version you downloaded in the following examples.
These commands inspect files without installing or running them.

### Check the file SHA-256

In PowerShell, open the folder containing the download and run:

```powershell
$package = '.\voidline-v0.0.2-windows-x64-v2.exe'
Get-FileHash -LiteralPath $package -Algorithm SHA256
```

For an APK, set `$package` to its filename instead. In the manifest's
`artifacts` array, find the entry whose `name` matches the filename. Compare
all 64 hex characters of `Hash` with its `sha256` field and GitHub's asset
digest. For releases with `SHA256SUMS`, compare the same entry there as well.
Letter case is immaterial. Stop if any value differs.

### Check the Windows signer

After the file-hash check, run this against the Windows EXE:

```powershell
$signature = Get-AuthenticodeSignature -LiteralPath $package
$signature | Format-List Status, StatusMessage
if ($null -eq $signature.SignerCertificate) {
    throw 'The package has no readable signing certificate.'
}
$certificateHasher = [System.Security.Cryptography.SHA256]::Create()
try {
    $certificateHash = $certificateHasher.ComputeHash($signature.SignerCertificate.RawData)
    [System.BitConverter]::ToString($certificateHash).Replace('-', '')
} finally {
    $certificateHasher.Dispose()
}
```

Compare the last line with `signers.windows_certificate_sha256` in the release
manifest and the fingerprint in the notes when present. The digest covers the
certificate's DER bytes. It differs from the package hash and the certificate's
usual SHA-1 `Thumbprint` field.
[Microsoft's signature command reference](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature)
describes the signature information returned by the command.

Pre-1.0 packages use the project's fixed self-signed certificate, so the
expected `$signature.Status` is `UnknownError`, with a `StatusMessage` saying
the certificate chain ends in an untrusted root. `Valid` is also fine if
Windows already trusts the signature. In both cases the package hash and the
certificate SHA-256 must match the release. Stop for any other status or
message (such as `NotTrusted`, `HashMismatch` or `NotSigned`) or a different
signer certificate. Do not import the certificate into Root or Trusted
Publisher to hide the warning. The identity policy is in
[Code signing](CODE_SIGNING.md).

### Check the Android signer

On a computer with Java and Android SDK Build Tools installed, use
[apksigner](https://developer.android.com/tools/apksigner) to verify the APK and
print its certificate. Replace the tool path with your installed Build Tools
directory:

```powershell
$apksignerPath = 'C:\path\to\Android\Sdk\build-tools\<version>\apksigner.bat'
& $apksignerPath verify --verbose --print-certs '.\voidline-v0.0.2-android-arm64-v8a.apk'
if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed.' }
```

The command must succeed. Compare **Signer #1 certificate SHA-256 digest** with
`signers.android_certificate_sha256` in the release manifest and the fingerprint
in the notes when present. Use the certificate digest. Check the APK file hash
separately as described above. You can then copy that verified file to the
Android device.

### Check the build provenance

For packages built by the tag workflow, verify the attestation with GitHub CLI.
Use the same published tag and package as above. The v0.0.2 packages came from
the manual release workflow on main. Use the manifest and platform signature
checks above for that version. [v0.0.2 build](https://github.com/kismetpro/Voidline/actions/runs/52023085561)

```powershell
$tag = 'v0.0.6'  # Replace with the published tag for this package.
$package = ".\voidline-$tag-windows-x64-v2.exe"
gh attestation verify $package --repo kismetpro/Voidline --source-ref "refs/tags/$tag" --signer-workflow kismetpro/Voidline/.github/workflows/release.yml
if ($LASTEXITCODE -ne 0) { throw 'Build provenance verification failed.' }
```

This checks the file against the repository, source tag and release workflow
that produced its attestation. See the
[GitHub CLI reference](https://cli.github.com/manual/gh_attestation_verify) for
authentication and verification options. A missing attestation does not count
as a pass; do not use a file that reports a mismatch.

Do not run a package that asks you to disable antivirus, the firewall or endpoint
public-key checks. Stop if the filename, version, architecture, hash or signer
does not match the release.

## Windows

1. Choose the EXE for native x64 or ARM64 Windows and complete the checks above.
2. Run it, read the license agreement and select its acceptance checkbox. The
   first page shows the version and installation folder. Use **Change
   installation folder** to choose another location, or **Language** to change
   the installer's language. Voidline's app language is configured separately.
3. Choose **Install** and approve Windows' administrator request. Progress and
   the result stay in the same installer window, which names the current step,
   such as updating program files or setting up the background service.
4. On **Installation complete**, optionally select **Create a desktop shortcut**
   (off by default). **Open Voidline after setup** is selected by default. Under
   **More options**, **Start Voidline when I sign in to Windows** reads your existing
   setting and is off for a new user. These choices affect only the Windows user
   who opened the installer. Choose **Finish** or **Finish and open**.

If an optional setting fails, Voidline remains installed. The page identifies the
unfinished setting and offers a retry or **Skip and finish**. A shortcut owned
by another application is not overwritten. You can always open Voidline from the
Start Menu. Installation itself does not start a
VPN or change your saved automatic-connection preference.

Windows limits [Run commands](https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys)
to 260 characters, including quotes and the `--background` argument. If the
installation path makes the command longer, Voidline leaves login startup
off. Choose a shorter installation path to use this option.

If installation requires a restart, desktop and login-startup choices remain
available. Opening Voidline is disabled until Windows restarts. Save your work
before choosing **Restart now**, or choose **Restart later**.

Voidline installs a separate Agent service for privileged network operations.
After installation, the app can start it without another UAC prompt. Ordinary
disconnect restores that connection's network settings and keeps Voidline's virtual
adapter for reuse. Full app exit starts adapter removal; Windows can take time
to finish it. See [Troubleshooting](#troubleshooting) if a restart or recovery fails.

### Tray and keyboard controls

The tray icon shows amber while connecting or reconnecting, green when
connected, red on error and no status dot while disconnected. Right-click it to
open Voidline, connect or disconnect, or change **TUN** and **System proxy**.
These switches use the same save and apply behavior as Home; system proxy is
unavailable while the HTTP local proxy
is off. **Disconnect and Exit** closes the app and starts adapter removal.

While the window is hidden or in the background, notifications report a session
that stays in reconnecting for five seconds, a connection error, and recovery
after an interruption that was announced. Brief reconnections and manual
disconnects stay silent. A notification names an active Kill Switch but does
not include Engine error details. Windows quiet hours still apply; clicking a
notification opens Voidline. The app remembers its window position, size and
maximized state.

| Shortcut | Action |
| --- | --- |
| **Ctrl+1**, **Ctrl+2**, **Ctrl+3** | Open Home, Chain proxy or Settings. |
| **Esc** outside a text field, **Alt+Left**, mouse back button | Leave a subpage; pages with unapplied drafts still require a choice. |
| **Ctrl+S** | Apply changes through the visible apply bar when available. |
| **F5** | Refresh the VPN Gate list, diagnostics timeline or Profiles on that page. |

Apply and refresh shortcuts pause while their page is covered by a dialog or
popup. Section changes still check for unapplied edits on pages with drafts;
live Chain proxy choices are saved immediately. These shortcuts do not
apply to Android or Android TV.

### Upgrade

Use the app's [update flow](#updates), or run a verified newer official EXE.
The installer asks Voidline to disconnect and exit, including when closing its
window would normally leave it in the tray. An unresponsive older process may
be forcibly closed after the installer's timeout.

Upgrades keep the install directory, accounts, credentials, settings, logs,
caches and recovery records. Downgrades are rejected. Same-version replacement
also replaces equal-version and unversioned application files together, so the
GUI, Engine and Agent stay in sync.

If an older installation fails to uninstall, keep its recovery journal and
network state. Upgrade with a verified, newer Voidline installer so the newer
Agent can retry recovery. If recovery still fails, stop and report the error
with sanitized diagnostics.

An upgrade stops with an error only if it cannot remove Voidline's firewall
(WFP) rules, which could otherwise leave the computer offline. Other leftover
network state is retried by the newer version after the upgrade.
The implementation and recovery ordering are documented in
[Windows lifecycle](windows-lifecycle.md#upgrade-ordering-and-payload-replacement).

### Uninstall

1. Open **Settings → Apps → Installed apps**, or **Programs and Features**, and
   choose Voidline's uninstall action.
2. Leave **Also delete my local data** unchecked to keep your accounts, profiles,
   settings, logs, caches and saved credentials for a later reinstall. Selecting
   it shows a warning and changes the final button to **Uninstall and delete
   data**, which permanently deletes only the current Windows user's Voidline data.
3. Choose **Uninstall** and keep the window open until it shows the result.
   Windows may ask for administrator approval separately for removal and
   installer-record cleanup. The window reports each stage; when a stage cannot
   be cancelled, wait for it to finish.

You can also reopen the installer EXE and choose **Uninstall**; the same
uninstall window opens where the installer window was. If the program was removed but its installer records could not be
cleaned up, **Retry** repeats only that cleanup. Other failures return to the
confirmation page after checking the installed state; deleting personal data
is never automatically retried. A deletion that already started may have
removed some data even when uninstall later fails. **View details** shows the
stage, error code and counts of the installer's progress sessions, and **Save
details** writes only that limited report.

Uninstall disconnects Voidline, restores its route, DNS, proxy and firewall state,
and removes its virtual adapter, service and program files. The shared Wintun
driver package stays because another app may use it. Only a failure to remove
Voidline's firewall rules stops uninstall. Other cleanup that cannot finish no
longer blocks removal: settings on the removed adapter disappear with it, the
adapter itself is removed by Windows (at the latest after a restart), and the
unfinished record stays in `%ProgramData%\Voidline\agent` for a later reinstall
and for diagnostics. If a proxy setting remains, turn off the manual proxy in
**Settings → Network & internet → Proxy**. Report such cases rather than
manually deleting network resources.

Uninstall also removes Voidline's saved window position. If the installer's own
records cannot be located or verified, for example after disk-cleanup tools
removed `C:\ProgramData\Package Cache`, Voidline is still removed and **View
details** notes that installer-record cleanup was skipped; this hidden record
does not block a later installation.

Repair, Modify and Patch are unsupported. To reinstall, use a supported major
upgrade or uninstall and reinstall with data deletion left off. Running the EXE
again also offers removal with the same default-off data-deletion option.

Administrators should use the registered quiet uninstall command. Direct MSI
removal cannot clean an EXE bundle's registration; see
[administrator automation](windows-lifecycle.md#uninstall-and-administrator-automation).

If the result says Windows must restart, choose **Restart later** or **Restart
now**. The latter first asks you to save your work. Windows may still ask you
to close applications with unsaved work; the uninstaller does not force them
to close.

## Linux

Use the [Linux desktop guide](LINUX_DESKTOP.md) to select one installation
format, verify the Ed25519 manifest, install the service and unlock the session
keyring. Updates require confirmation; removal restores Voidline's network changes
before deleting the service and keeps personal data.

## Android and Android TV

Choose arm64-v8a for ARMv8, x86_64 for x64, or armeabi-v7a for ARMv7. If you do
not know the architecture, use the universal APK. Check its hash and signer
before installing or upgrading.

Download APKs only from [Voidline on GitHub Releases](https://github.com/kismetpro/Voidline/releases).
Check the package name `io.github.kismetpro.voidline` and the release certificate
fingerprint listed in the release notes.

> [!IMPORTANT]
> The v0.0.6 package and signing certificate are unregistered in Android
> Developer Console. Android may prompt you about the installation source or
> restrict installation and updates, depending on your device and region.
> If Android blocks installation, stop and leave device protections enabled.
> See [Android developer verification](https://developer.android.com/developer-verification)
> and [Voidline's signing policy](CODE_SIGNING.md#android-developer-verification).

Android asks for optional notifications on Home. The system asks for VPN
permission when a connection needs VPN output. Granting this permission
may disconnect another active VPN.

Open **Settings → Proxy** and choose **VPN** under **Device
traffic**, and the SOCKS5 or HTTP proxy with the switch at the top of its own
section. Then connect from Home. Proxy-only operation does not start a VPN. If Android has revoked VPN
consent, enabling VPN output requests it again.

### Quick Settings control

Add Voidline's tile in Android's Quick Settings editor. Opening Quick Settings asks
the VPN service for current state; tapping the tile toggles the VPN frontend
without opening the app. While the tile shows a checking or working state you
can tap it again, for example after the service restarted. The tile reflects
the service's actual state, which can differ from what you tapped. If it cannot
reach the service, it opens the app to handle permissions or errors. The tile
and launcher shortcut use the last connected account only while it is still
selected and VPN output is enabled. Neither starts a new VPN while cleanup
is pending. The launcher Connect shortcut leaves a running session or retained
VPN protection in place. After switching accounts, connect once from Home
before using the tile. Restoring the app from Recents does not
repeat an earlier Connect or Disconnect shortcut. The tile does not replace
Always-on VPN and system blocking.

### Keep apps blocked when the VPN ends

The in-app Kill Switch blocks traffic while Voidline connects, reconnects or
switches a chain exit, as long as the VPN service is running. It cannot keep
blocking once the VPN process ends; without Android's system blocking, apps
then use the network directly. Chain-specific behavior is in the
[chain protection rules](CHAIN_PROXY.md).

Open **Settings → Connection & protection → Open Always-on VPN settings**. Enable
both **Always-on VPN** and **Block connections without VPN**.

To connect automatically after a reboot, also enable **Start Voidline when you
sign in** under **Settings → Application** (on Android it starts Voidline after the
device restarts) and **Connect the current account automatically on start**
under **Connection & protection**.

### Per-app proxy

This setting is shared across accounts and takes effect when the VPN is on.
Choose one mode:

- **All apps use the VPN** turns the filter off.
- **Proxy only selected apps** sends only checked apps through the VPN; newly
  installed apps must be selected.
- **Bypass selected apps** lets checked apps connect directly, outside the VPN.
  Every other app, including newly installed ones, uses the VPN. Bypassed apps
  do not pass through Voidline, so its DNS, Ads and routing rules do not apply to
  them. If every bypassed app has been uninstalled, all apps use the VPN.

Each mode keeps its own list, so switching modes does not move a selection.
**Select visible** checks the apps currently shown in the selected mode and
does not change the mode. Voidline itself is not listed.

With **Block connections without VPN** enabled, apps outside the VPN (unchecked
apps in **Proxy only selected apps**, or checked apps in **Bypass selected apps**) are blocked instead of
using the network directly.

### Remove the app

Android removes Voidline's private data and Keystore entries during uninstall.
You can export an account as `config.json` beforehand and import it again after
a reinstall ([import and export](CONFIG_IMPORT_EXPORT.md)). The file holds only
that account's credentials and endpoint addresses: it carries no settings,
License Key or other accounts, and is stored in plain text, so keep it private.
Secrets are excluded from diagnostics and ordinary settings backups.

## Updates

With automatic checks enabled, Voidline checks once when a new app process starts.
Returning from the background or reopening the window does not trigger another
check. **Check now** always makes a live request. Only non-prerelease GitHub
Releases are offered.

The Settings page shows the version, architecture and size before downloading.
Choose **Download** to begin; it can be cancelled and retried. The app checks the
package against the same release's manifest, size, hash and signing requirements.
Failed and partial downloads are removed; abandoned packages expire after seven days.

- Windows: choose **Restart and update**. Voidline saves settings and disconnects,
  then the platform installer runs without forcing a reboot. The app restarts
  after installation unless Windows requires a reboot.
- Linux: choose the update action and authorize installation after verification.
  The package format stays the same; apt/dnf installs deb/rpm, and AppImage
  replacement coordinates the matching background service.
- Android: choose **Install update** and accept Android's installer confirmation.
  Android may first ask for permission to install unknown apps.

Updates are not installed without confirmation. Detailed package checks are in
[the update verification reference](RELEASE.md#in-app-update-verification).

<a id="direct-country-dns-privacy"></a>

## Direct-country and custom-domain DNS privacy

Country-based and custom-domain direct rules are optional. System DNS sends
matching domain queries to the current network's DNS servers outside the VPN;
DoH and DoT send them to your chosen encrypted resolver without a plaintext
fallback.

Other remote VPN queries use the WARP tunnel or the selected final chain exit.
Configure WARP Plain DNS, DoH or DoT in **Settings → Advanced network settings →
WARP DNS**, then **Apply changes**; changing a connected session's DNS reconnects
it. These settings do not replace the final chain exit's DNS policy.
HTTP/SOCKS5 chain DNS defaults to verified Cloudflare® DoH through that proxy;
explicit custom or non-default inherited DNS uses TCP. Application-selected
UDP/53 queries through these exits use TCP to the selected resolver without a
physical DNS fallback. Apps
with their own encrypted DNS hide names from Voidline, which then classifies
destinations by IP. See [WARP exit DNS](WARP_DNS.md),
[chain DNS choices](CHAIN_PROXY.md#http-and-socks5-exits--http-与-socks5-出口) and
[Direct DNS](encrypted-direct-dns.md) for setup and limitations.

Rule downloads can start while disconnected, but still obey Android Lockdown
and any remaining Windows Kill Switch. A blocked download can be retried and does
not replace a valid cached ruleset.

## Troubleshooting

| Problem | What to do |
| --- | --- |
| Windows shows an unknown publisher | Check the official file hash and certificate SHA-256. The fixed self-signed certificate is expected before v1.0; do not add it to a trust store. |
| A Voidline adapter remains after disconnect | It is retained for reuse. Fully exit the app to start removal. |
| A connection reports recovery or adapter-removal failure | Keep the recovery journal. Report the error with sanitized diagnostics; do not remove services or network objects manually. |
| Android apps cannot connect with per-app filtering | Check the mode, the selected apps and system blocking settings. Apps outside the VPN are blocked when Block connections without VPN is on. |
| A setting is saved but not active | Follow the pending-state message. Some changes apply only on the next manual connection. |

Use [Network Doctor](network-doctor.md) for local checks. Keep credentials and
raw diagnostic bundles out of public Issues; use [Security policy](../SECURITY.md)
for suspected vulnerabilities.

---

WARP is a trademark and/or registered trademark of Cloudflare, Inc. in the United States and other jurisdictions.
