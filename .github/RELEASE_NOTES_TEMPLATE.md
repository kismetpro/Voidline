<!--
Before tagging, compare with the previous stable release and update the summary,
upgrade warning, both Highlights lists and the changelog base. Include only fixes
to previously shipped behavior. See docs/RELEASE.md for the review checklist.
-->

## Voidline {{release_tag}}

Home now shows upload and download activity together. You can change the exit or check for an update there. Disconnect also cancels queued connection attempts.

> [**Before you upgrade**](https://github.com/{{repository}}/blob/{{release_tag}}/docs/INSTALLATION.md#configuration-compatibility-when-upgrading)<br>
> Voidline v0.0.2 and this release both use configuration schema 31. Back up your installation, user data and platform-protected credentials before upgrading. An account export contains private credentials and covers only part of your data.

## ✨ Highlights

### Home and connections

📊 **Follow traffic on Home** with smoother upload and download charts.<br>
🔄 **Change a chain node** from the selected provider or browse your imported configurations.<br>
🛑 **Disconnect during startup** to cancel pending attempts. Android checks the final connection state if it misses the last event.<br>
📦 **Start an update from Home** and confirm the installation in your platform installer.

### WARP exit regions

🌍 **Choose a regional helper** directly in the exit picker.<br>
📡 **Switch networks** with faster recovery when the existing WARP session can resume.<br>
🙏 Thanks to @FrgfA4ftfzTdfyyyr5f6tESD3 for the reference implementation that inspired WARP exit regions. [warp-migration-engine-luajit](https://github.com/FrgfA4ftfzTdfyyyr5f6tESD3/warp-migration-engine-luajit) · [#228](https://github.com/GeorgeXie2333/usque-app/issues/228)

### Settings and desktop services

🖥️ **New profiles** enable the local HTTP proxy on loopback port 18643 alongside TUN.<br>
🔁 **Subscription edits** take precedence over older refresh results. Deleting a subscription stops its active probe.<br>
🐧 **Linux deb and RPM packages** install a dedicated Voidline service. Start TUN from your desktop account after installation.<br>
🪟 **Windows** handles short file conflicts when saving settings and tracks system proxy cleanup across tunnel changes.

<details>
<summary>🇨🇳 中文版更新亮点（点击展开）</summary>

### 首页与连接

📊 **首页流量图** 同时显示上传和下载，曲线更新更平滑。<br>
🔄 **更换链式代理节点** 时，可以按服务商切换，也可以浏览已导入的配置。<br>
🛑 **启动期间断开连接** 会取消排队的连接请求。Android 遗漏最后一次状态通知时会主动核对断开结果。<br>
📦 **从首页发起更新**，再通过系统安装程序确认安装。

### WARP 出口地区

🌍 **选择地区辅助节点** 可以直接在出口选择器中完成。<br>
📡 **切换网络** 时，能继续使用的 WARP 会话可以更快恢复。<br>
🙏 感谢 @FrgfA4ftfzTdfyyyr5f6tESD3 分享参考实现，为 WARP 出口地区选择功能提供了灵感。[warp-migration-engine-luajit](https://github.com/FrgfA4ftfzTdfyyyr5f6tESD3/warp-migration-engine-luajit) · [#228](https://github.com/GeorgeXie2333/usque-app/issues/228)

### 设置与桌面服务

🖥️ **新建配置** 默认同时启用 TUN 和本地 HTTP 代理，代理监听回环地址的 18643 端口。<br>
🔁 **编辑订阅** 后，较早发起的刷新会保留最新修改。删除订阅时会停止相关测速。<br>
🐧 **Linux deb 和 RPM 安装包** 会安装独立的 Voidline 服务，安装后可以用桌面账户启动 TUN。<br>
🪟 **Windows** 保存设置时会短暂重试被占用的文件，并在切换隧道时跟踪系统代理清理进度。

</details>

## 📥 Downloads

> [!IMPORTANT]
> **Android and Android TV** APKs are available only from GitHub Releases. The package and signing certificate are unregistered in Android Developer Console. Android may restrict installation or updates on your device. [Check installation requirements](https://github.com/{{repository}}/blob/{{release_tag}}/docs/INSTALLATION.md#android-and-android-tv).

| Platform | Download |
| :---: | :---: |
| ![Windows](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/windows.svg?raw=true)<br>**Windows 10 2004+ (build 19041)** | [![EXE x64-v2](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/windows-x64-v2.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-windows-x64-v2.exe) [![EXE ARM64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/windows-arm64.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-windows-arm64.exe) |
| ![Apple](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/apple.svg?raw=true)<br>**macOS 13+** | [![DMG Apple Silicon (arm64)](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/macos-arm64.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-macos-arm64.dmg) [![DMG Intel (x86_64)](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/macos-x86_64.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-macos-x86_64.dmg) |
| ![Linux](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux.svg?raw=true)<br>**Linux**<br><sub>Ubuntu 22.04+ · Debian 12+ · Fedora · systemd</sub> | [![AppImage amd64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux-amd64-appimage.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-linux-amd64.AppImage) [![deb amd64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux-amd64-deb.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-linux-amd64.deb) [![rpm amd64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux-amd64-rpm.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-linux-amd64.rpm)<br>[![AppImage arm64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux-arm64-appimage.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-linux-arm64.AppImage) [![deb arm64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux-arm64-deb.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-linux-arm64.deb) [![rpm arm64](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/linux-arm64-rpm.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-linux-arm64.rpm) |
| ![Android](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/android.svg?raw=true)<br>**Android 8.0+ (API 26)**<br><sub>Android TV supported</sub> | [![APK ARMv8 (arm64-v8a)](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/android-arm64-v8a.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-android-arm64-v8a.apk) [![APK x64 (x86_64)](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/android-x86_64.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-android-x86_64.apk)<br>[![APK ARMv7 (armeabi-v7a)](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/android-armeabi-v7a.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-android-armeabi-v7a.apk) [![APK Universal](https://github.com/{{repository}}/blob/{{release_tag}}/docs/assets/release/android-universal.svg?raw=true)](https://github.com/{{repository}}/releases/download/{{release_tag}}/voidline-{{release_tag}}-android-universal.apk) |

> [!TIP]
> Download packages only from this release. Use the **EXE** on Windows. The MSI packages are for in-app updates, and the app downloads the `.utb` Tunnel connectors itself. On Android, choose **Universal** if you’re unsure which APK to use.

<details>
<summary>Connection behavior and privacy</summary>

- [**WARP regions**](https://github.com/{{repository}}/blob/{{release_tag}}/docs/WARP_EXIT_REGION.md) use MASQUE HTTP/3. Smart selection can contact several temporary servers, including volunteer servers. The actual exit country may differ from your selection. If all attempts fail, the connection stops.
- **VPN Gate chain proxies** carry your traffic for the entire session. The exit IP can change when Voidline switches servers.
- [**Windows per-app routing**](https://github.com/{{repository}}/blob/{{release_tag}}/docs/DESKTOP_PER_APP.md) requires a dual-stack CONNECT-IP tunnel, tunnel DNS and Kill Switch. Saving the list alone changes no routes. Approved direct connections can expose your regular public IP even with Kill Switch on. Approval ends when you disconnect.
- [**Proton VPN**](https://github.com/{{repository}}/blob/{{release_tag}}/docs/PROTON_VPN.md) uses your current network for account setup.
- [**Account exports**](https://github.com/{{repository}}/blob/{{release_tag}}/docs/CONFIG_IMPORT_EXPORT.md) contain the private key and access token in plain text. Keep exported files private.
- **Android blocking** prevents excluded apps from going online when **Block connections without VPN** is enabled.
- **macOS** requires the background service for system-wide VPN (TUN) and system proxy. Install it during setup or in Settings. Local HTTP and SOCKS5 proxies work without it.

</details>

## 🔐 Verify before installing

Compare the file's SHA-256 with [SHA256SUMS](https://github.com/{{repository}}/releases/download/{{release_tag}}/SHA256SUMS) and check the signer below. Stop if anything differs. [Step-by-step guide](https://github.com/{{repository}}/blob/{{release_tag}}/docs/INSTALLATION.md#verify-before-installing)

| Signer | SHA-256 / key |
| --- | --- |
| Windows Authenticode | `{{windows_signer_sha256}}` |
| macOS self-signed certificate | `{{macos_signer_sha256}}` |
| Linux Ed25519 public key | `{{linux_ed25519_public_key}}` |
| Android release certificate | `{{android_signer_sha256}}` |

Mac DMGs carry the project signature and GitHub build provenance. Apple notarization is unavailable with this identity. [Verify the DMG](https://github.com/{{repository}}/blob/{{release_tag}}/docs/CODE_SIGNING.md#configure-and-verify-macos-release-signing)

Pre-1.0 packages are self-signed, so Windows may show an unknown-publisher warning. Linux packages are verified with the `.manifest.json` and `.sig` files ([Linux guide](https://github.com/{{repository}}/blob/{{release_tag}}/docs/LINUX_DESKTOP.md)). Also attached: [release manifest](https://github.com/{{repository}}/releases/download/{{release_tag}}/release-manifest.json) and per-package SPDX SBOMs.

## 💬 Feedback

[Report a bug](https://github.com/{{repository}}/issues/new?template=bug.yml) · [Request a feature](https://github.com/{{repository}}/issues/new?template=feature.yml) · [Report a security issue privately](https://github.com/{{repository}}/security/advisories/new)

Remove credentials, tokens and personal addresses from logs before sharing them.

[Full changelog](https://github.com/{{repository}}/compare/v0.0.2...{{release_tag}})

---

Cloudflare and WARP are trademarks and/or registered trademarks of Cloudflare, Inc. in the United States and other jurisdictions.
