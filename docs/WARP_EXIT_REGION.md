# WARP exit region / WARP 出口地区

## How it works

A WARP exit region keeps the connection on Cloudflare WARP and changes only the
country it exits in. It is not a chain proxy:

1. A temporary server (built-in IPv6, Proton VPN, VPN Gate or a Tor country
   exit) opens the WARP connection, so Cloudflare assigns an exit in that
   country. Proton VPN, VPN Gate and Tor helpers are reached through a private
   WARP (MASQUE) connection unless **Connect directly to this server** is on.
   Tor has no direct option: its guard connections stay inside WARP.
2. The same WARP connection then moves back to your network and talks to
   Cloudflare's official endpoint directly.
3. The setup stream closes and WARP starts carrying traffic. Voidline
   then checks the exit country, and reconnects through another server if it is
   not the one you chose.

| | WARP exit region | [Chain proxy](CHAIN_PROXY.md) |
| --- | --- | --- |
| Traffic path | Application → WARP → Internet | Application → WARP → chain exit → Internet |
| Speed and latency | No relay after setup | Every packet also crosses the third-party server |
| Who handles your traffic | Cloudflare, as with ordinary WARP | Cloudflare and the third-party server |
| Exit IP | Cloudflare WARP, in the chosen country | The third-party server |

The countries on the **WARP** side of the Home picker start with a short summary
that expands to the steps and this comparison under **How it works**. The editor shows the same explanation,
expanded until a region is saved. The first confirmation of a country exit,
including through a scene, always shows all of it. Server counts and source
names in the country lists describe the temporary servers available for setup,
not where traffic goes.

## Get started

1. On **Home**, select the exit location under the connection status, or open
   **Proxy → WARP exit region**. If prompted, set up a [Proton VPN](PROTON_VPN.md)
   account or choose **Download server list** for [VPN Gate](VPN_GATE.md). Connecting
   to ordinary WARP first can help if registration or the download is blocked.
   One ready source is enough. A local Proton server list or a verified public
   VPN Gate server lets you skip setup. An IPv6 preset alone cannot complete it.
2. On Home, pick a country. In the full editor, the **Exit** control offers
   **Default**, **Country** to request a country or region, and **Server** to
   use a specific helper. Open **Server sources** to manage accounts or refresh
   the list.
3. Apply. Voidline explains any temporary adjustments when enabling a region.
   The first time you choose a country, including through a scene, the
   confirmation also explains how the exit works and which helper sources may
   be contacted. Using a manual server leaves this prompt for later. An upgrade
   from a version that used a shared acknowledgment can show it once more.
   After confirmation, changing only the country skips this prompt. Cancel
   keeps the current settings and connection. If connected, changing the
   active selection rebuilds WARP. Otherwise, choose **Connect** when ready.
4. To restore saved transport settings, choose **Default**. You can
   then enable a long-lived [chain proxy](CHAIN_PROXY.md).

### Automatic region with Tor

On **Home → WARP → Tor**, select **Automatic (random region)**. This is the
first option and the default for a new region in the editor when Tor is
available. Existing country choices stay in place. The ordinary **Default**
exit still opens WARP without a helper.

Tor chooses an exit without a country restriction for the WARP handshake.
After migration, Home shows the measured WARP country. Reconnecting can
yield the same country. Pick a specific country to require a match.

### Keep Tor ready for WARP regions

**Settings → Keep Tor ready for WARP regions** is off by default. When enabled,
once setup is complete and the selected account is ready, opening Voidline
starts Tor through a dedicated WARP connection in the background. This connection has
no VPN interface or local proxy listeners. Disconnecting the VPN leaves it
running while the app is alive. It continues to use data and battery.

Smart and manual Tor helpers share this client. If startup is still in progress,
a request waits for it. When you change countries, Voidline sets the exit
country on a new Tor stream and can reuse a suitable circuit. Retries request
a separate circuit. A new country can still take time to reach, and the final
WARP handshake and migration run for each connection.

Turn the switch off to stop the background connection. Tor remains available
on demand through WARP. Android may reclaim the app process in the background.

### Home

The exit location under the connection status is also the quickest way to
change the exit. It reads:

| State | Home shows |
| --- | --- |
| Disconnected | The exit you have chosen: the requested country, the selected server, the chain exit with its source, or **Default exit**. |
| Connecting or reconnecting to a country | **Finding an exit in** the country, the server number out of the round's limit and the time left. After a change while connected, it names the newly chosen country, not the session being replaced. |
| Connected to a country | The requested country, marked **WARP**, above **Direct to Cloudflare WARP**. The country is checked in the background. If the exit is elsewhere, Voidline reconnects through another server. |
| Connected through the default exit | The detected exit, marked **WARP**. |
| Connected through a chosen server | The detected exit, marked **Manual**, above **Direct to Cloudflare WARP**. |
| Chain proxy | The exit's country or configuration name, marked with its source, such as **VPN Gate**. Proton VPN shows the flag and city of its server, or **Automatic** until one is chosen. Connected, the measured exit IP follows, or **Exit location not confirmed** if it could not be measured. |

Select it, or press Ctrl+L (⌘L on macOS) on desktop, to open the picker: a sheet
on phones and a dialog elsewhere. It has two sides, **WARP** and **Chain proxy**,
opens on the one in use, and starts with a note on what a choice does now. While
disconnected, the choice is saved at once and used when you connect. While
connected, choosing reconnects right away: for a country, WARP traffic pauses
for up to 2 minutes while an exit is found, and the connection stops if no
server leads to that country. Changes are unavailable while a connection is
starting or reconnecting, and the picker then says so.

- **WARP** starts with **Default** on a card of its own: WARP assigns the exit
  from your network location, without temporary servers. **Choose a country or
  region** below it has the summary from [How it works](#how-it-works), a search
  field for long lists, up to five **Recent** countries whose exit was verified,
  and every country with eligible servers, most servers first. To choose a
  specific server or manage sources, select **More options**.
- **Chain proxy** lists saved configurations and the [VPN Gate](VPN_GATE.md)
  countries. **Manage chain proxy** opens the full editor.

Exactly one exit is in effect. Choosing one switches the others off and keeps
their settings, including a configuration's own endpoint or Proton VPN server;
**Default** never turns a retained chain proxy back on. If the
saved proxy DNS mode works only with a chain proxy, choosing **Default** changes it to
DNS through WARP, which the confirmation states. When an exit cannot be reached
or none leads to the chosen country, the Home error offers **Choose another exit** next to **Start
diagnostics**, and for a region also **Use default exit and reconnect**. Voidline never falls back to another country on its own.
The recent list stays on the device, is cleared with app data and is not exported.

### Country

Choosing a country uses Smart selection. Search by local name, English name or two-letter code. Regions are sorted by
their combined number of eligible servers, including servers beyond the first
page or connection budget. Each source counts its own distinct servers.

| Source | What counts |
| --- | --- |
| Built-in IPv6 | One per supported region when the physical network has IPv6 and the WARP account has a matching preset. Available for the US, Germany, Finland, the Netherlands, the UK and Malaysia. |
| Proton VPN | Each logical server once across all ready accounts. Voidline checks the selected account's permissions again when connecting. |
| VPN Gate | Each eligible public IP once. Recent passes get priority in the mirror pool. Expired or missing tests still count. Unsupported configurations and confirmed failures are excluded. |
| Tor | One per country where the embedded Tor network is expected to have an exit relay; the actual relay is chosen while connecting. Requires no account or download. |

The first VPN Gate download is manual. Once a list exists, opening the editor
refreshes it if it is over an hour old. During setup of a connection, a missing
eligible server in the target region can also trigger a refresh via WARP.
If the mirrors cannot supply a usable directory, Voidline also tries the
[official VPN Gate CSV](VPN_GATE.md#directory-and-saved-configuration).

Smart starts available sources together. Multiple services, including volunteer
servers, may be contacted even when another source wins. Home and the editor show
the round's progress and, once connected, the kind of source that won, such as
**Connected through Proton VPN**. Only source kinds and country codes leave the
connection: never a server address, name, identifier or account. Each source tries one
candidate at a time. The round allows up to five candidates in 120 seconds,
with up to 40 seconds per attempt. The Tor helper may use the remaining round
budget (up to 120 seconds) to bootstrap and build a strict-country circuit.
Ties and simultaneous requests for remaining slots favor IPv6, then Proton VPN,
then VPN Gate, then Tor. Each IPv6 preset is used only
for a temporary WARP session. The configured long-term endpoint stays unchanged.
The Tor helper opens a private WARP HTTP/2 CONNECT-IP connection through
the Tor country exit for the target H3 handshake. After migration, this
temporary connection closes. The background Tor client can stay ready for
the next request. Application traffic goes directly through WARP.

With Automatic WARP endpoints, the temporary H2 connection tries up to three
distinct IPv4 endpoints from the account's H2 pool. Each retry requests a fresh
Tor circuit, including after a pin refresh. A rejected endpoint closes immediately.
Another candidate can win only after its own pin and authentication checks pass.
Fixed endpoints keep their configured target. Authentication or socket protection
failures stop the current search.

The first session that completes its migration wins. Completed means that
Cloudflare has acknowledged a full-sized packet sent directly from your network.
Voidline closes the setup stream, cancels the other attempts, waits for their cleanup and
then forwards WARP traffic at once.

The country is checked over the running session. Selecting Japan, for example,
expects `loc=JP` with WARP active from Cloudflare's trace endpoint at `1.1.1.1`,
or at `2606:4700:4700::1111` when WARP has no IPv4. A failed lookup is repeated
twice within a few seconds. Then:

- **The country matches.** It is added to **Recent**.
- **It is another country.** Traffic pauses, as in any reconnect, and a new round
  starts without that server. Until the answer arrives, usually within a second
  or two, traffic can leave through the WARP exit of another country. It never
  leaves outside WARP.
- **No answer, or no country in it.** The session keeps running.

Servers that led to another country count towards the five candidates. When none
is left, the connection stops. The public IP can change on reconnection. Websites
may locate that IP differently; Home shows the country Cloudflare reports.

### Server

Pick a helper without choosing a country. Voidline measures the helper's location
through its own connection. If the lookup fails, **Region unknown** is shown
and migration continues. The session carries traffic as soon as its migration
completes, whatever country it exits in. **Home** shows the detected WARP
exit country and flag, just as it does for direct WARP and a country exit. The helper's
location can differ. To check it, open **Proxy → WARP exit region** and look
for **Server region at setup**.

| Selection | What happens |
| --- | --- |
| VPN Gate | Choose one server from the directory or favorites. Voidline reaches it through temporary MASQUE. |
| Proton VPN | Choose one account and a server, or select **Automatic** across all countries available to that account. The temporary MASQUE connection keeps the long-lived chain's server preference intact. |
| OpenVPN or WireGuard | Use an imported profile that can carry UDP to the WARP endpoint. WireGuard's allowed IPs must include that endpoint. |
| SOCKS5 | Requires UDP ASSOCIATE and a working TCP control channel. If the proxy rejects TCP CONNECT for the lookup, its region can remain unknown. Username and password authentication sends credentials in cleartext on the SOCKS link. |
| Tor | Choose **Automatic** or a Tor exit country. The Tor helper always connects through WARP; direct connection is not offered. |

Within 120 seconds Voidline retries only the selected helper, at most once.
Tor can use the time left in the round to bootstrap and build a circuit.
If it fails early, the retry shares the same deadline.
If it has been removed or changed, check the profile and choose it again.

Custom servers use MASQUE by default. **Connect directly to this server** exposes
your local network's source address to that server. For a LAN device, enter
its literal IP address. For another program's local SOCKS5 server, use
`localhost`, its listening port and the direct option. Give that program an
independent upstream. Voidline rejects its own listening ports and adds no
application bypass to fix a loop. A failed MASQUE attempt never switches to direct.

### Scope and recovery

- Each enabled VPN/TUN, SOCKS5 and HTTP entry uses the same WARP
  session. The system proxy continues to use the HTTP entry. Existing DIRECT,
  geographic bypass, app exclusions, LAN and REJECT rules keep their effect.
  Only traffic that should use WARP waits for a new session. System-wide blocking
  still depends on the platform and Kill Switch settings.
- WARP Free, WARP+ and Zero Trust use the selected account and its own endpoints.
  An organization can restrict the exit or prevent the country check. Only the
  target session handles private routes, private DNS and Mesh inbound traffic.
- The runtime uses one MASQUE HTTP/3 CONNECT-IP connection. The confirmation
  shows the temporary changes, including remote resolution if the saved proxy
  DNS mode needs L4. Stored preferences remain available when the mode is off.
  If CONNECT-IP needs the saved proxy for edge DNS, switching off the region
  asks you to confirm returning to that proxy.
- In **Profiles**, edit [a scene](SCENARIOS.md) to save the Smart country
  or manual helper reference and applicable direct option. Observations and
  the Smart winner are ephemeral. Applying a scene keeps the global entry switches.
- On a network change, forwarding pauses. If Wi-Fi disconnects before mobile
  data is ready, Voidline waits for a usable network without consuming helper
  attempts. After moving the current H3 session, Voidline clears the previous
  country verification, resumes traffic and checks the new exit. Smart starts
  a new round if the exit is in another country. Manual keeps the original
  helper observation. If the lookup cannot identify the country, it stays
  unknown. A failed migration,
  or loss of the session, starts a new round. Manual then measures the same helper
  again. **Disconnect** cancels
  recovery. After exhaustion choose **Connect** to retry.

## 工作原理

WARP 出口地区仍然连接 Cloudflare WARP，只改变出口所在的国家，并不是链式代理：

1. 先借助辅助节点（内置 IPv6、Proton VPN、VPN Gate 或 Tor 国家出口）建立 WARP 连接，使 Cloudflare 分配该国家的出口。
   除非开启**直连此节点**，Proton VPN、VPN Gate 和 Tor 辅助节点都经一条私有 WARP（MASQUE）连接访问。Tor 不提供直连选项，其守卫连接始终位于 WARP 内。
2. 随后同一条 WARP 连接迁回你的网络，直连 Cloudflare 官方端点。
3. 关闭本次建连使用的辅助通道，WARP 开始承载流量。随后核验出口国家，不是所选国家时自动切换到其他辅助节点并重新连接。

| | WARP 出口地区 | [链式代理](CHAIN_PROXY.md) |
| --- | --- | --- |
| 流量路径 | 应用 → WARP → 互联网 | 应用 → WARP → 链式出口 → 互联网 |
| 速度与延迟 | 建连后不经任何中转 | 每个数据包都要再经过第三方节点 |
| 谁经手你的流量 | Cloudflare，与普通 WARP 相同 | Cloudflare 和第三方节点 |
| 出口 IP | Cloudflare WARP，位于所选国家 | 第三方节点 |

首页选择面板 **WARP** 一侧的国家列表上方有一段摘要，展开**工作原理**可查看上述步骤和对比。设置页显示同样的说明，保存地区前默认展开。
第一次选择国家出口（包括通过场景）时，确认框始终完整显示这些内容。国家列表中的节点数量和来源名称指可用于建连的辅助节点，
并非流量去向。

## 开始使用

1. 在**首页**点连接状态下方的出口位置，或进入 **代理 → WARP 出口地区**。如果看到引导，可以先连接普通 WARP，方便注册或下载。
   设置 [Proton VPN](PROTON_VPN.md) 账号，或在 [VPN Gate](VPN_GATE.md) 下选择**下载服务器列表**。
   已有无需重新登录且有可选服务器的 Proton 账号，或本地已有合格的 VPN Gate 公开节点，就可以直接进入。仅有内置 IPv6 端点时仍需完成引导。
2. 在首页直接选择国家。在完整设置页的**出口**选项中，**默认**使用 WARP 分配的出口，需要指定国家或地区时选择**按国家**，
   需要固定辅助节点时选择**指定节点**。可随时在**辅助节点来源**管理账号或刷新列表。
3. 应用更改。开启地区时，Voidline 会说明临时调整的设置。第一次选择国家时（包括通过场景启用），
   确认框还会说明工作原理以及可能联系的辅助节点来源。先用手动节点不会跳过这条提示。从共用确认记录的旧版本
   升级后，可能会再次看到这条说明。确认后只换国家不再询问。
   取消会保留原设置和连接。已连接时，更改生效中的选项会重建会话。未连接时，按需点击**连接**。
4. 选择**默认**即可恢复已保存的传输偏好。需要长期使用其他出口时，可另行启用[链式代理](CHAIN_PROXY.md)。

### 使用 Tor 自动选区

在**首页 → WARP → Tor** 下点击列表首项**自动选区（随机）**。支持 Tor 时，首次在选区编辑器里启用**按国家**也会预选此项。
已保存的国家选择会保留。普通的**默认**出口仍由 WARP 分配，无需辅助节点。

建连时由 Tor 自行选择出口，不限定国家。连接迁移后，首页显示 WARP 实测出口地区。重连时可能再次分配到同一地区。
需要核验出口国家时，直接选择具体国家即可。

### 后台运行 Tor，加快 WARP 选区

**设置 → 后台运行 Tor，加快 WARP 选区**默认关闭。开启后，完成首次设置且当前账号可用时，打开应用就会通过独立的 WARP 连接在后台启动 Tor。
这条连接不创建 VPN 接口，也不开放本地代理端口。断开 VPN 后，只要应用仍在运行，Tor 就会继续待命，并额外消耗流量和电量。

Smart 和手动指定的 Tor 辅助节点共用同一个客户端。如果 Tor 仍在启动，选区请求会等待它完成。
切换国家时，Voidline 为新建的 Tor 数据流指定出口国家，可复用符合条件的电路。失败重试时会请求另一条电路。
新国家的电路可能仍需时间建立，每次连接也仍需完成 WARP 握手和迁移。

关闭开关会停止后台连接。之后选用 Tor 辅助节点时，仍会按需通过 WARP 启动 Tor。Android 可能在后台回收应用进程。

### 首页

连接状态下方的出口位置同时是切换出口的最快入口：

| 状态 | 首页显示 |
| --- | --- |
| 未连接 | 已选的出口：目标国家、指定的辅助节点，或链式出口及其来源；未指定时为**默认出口**。 |
| 正在连接或重连到某国家 | **正在寻找**某国家**出口**、第几个节点（共几个）以及剩余时间。已连接时换国家，重连期间显示新选的国家，而非被替换的会话。 |
| 已连接到指定国家 | 所选国家，并标记 **WARP**，下方显示**直连 Cloudflare WARP**。国家在后台核验，出口不在所选国家时自动切换到其他辅助节点并重新连接。 |
| 已通过默认出口连接 | 实测出口，并标记 **WARP**。 |
| 已通过指定辅助节点连接 | 实测出口，并标记**手动**，下方显示**直连 Cloudflare WARP**。 |
| 链式代理 | 出口国家或配置名称，并标记来源，例如 **VPN Gate**。Proton VPN 显示所选服务器的国旗和城市，尚未确定服务器时显示**自动选择**。连接后显示实测出口 IP，无法测得时显示**出口位置未确认**。 |

点这一行，或在桌面端按 Ctrl+L（macOS 为 ⌘L），即可打开选择面板：手机上为底部面板，其他设备为对话框。
面板分为 **WARP** 和**链式代理**两侧，打开时停在当前使用的一侧，并说明选择后会发生什么：未连接时立即保存，连接时使用；
已连接时立即重新连接，指定国家时寻找出口最长约 2 分钟，期间暂停 WARP 流量，没有节点能到达该国家时断开连接。
连接建立或重连期间不能更改，面板会说明原因。

- **WARP** 最上方是单独一张**默认**卡片：WARP 按你的网络位置分配出口，不使用辅助节点。下方的**选择国家或地区**
  包含[工作原理](#工作原理)的摘要、最多 5 个曾核验通过的**最近使用**国家，以及所有有合格节点的国家
  （按节点数排序，列表较长时可搜索）。需要指定辅助节点或管理来源时，选择**更多选项**。
- **链式代理**列出已保存的配置和 [VPN Gate](VPN_GATE.md) 国家。**管理链式代理**可打开完整设置页。

同一时间只有一个出口生效。选择一个出口会关闭其他出口，并保留它们的设置，包括配置各自的端点或 Proton VPN 服务器；选择**默认**不会重新启用保留的链式代理。
如果已保存的代理 DNS 方式只适用于链式代理，选择**默认**会改为通过 WARP 解析，确认框会说明这一点。
出口无法连接，或没有节点能到达所选国家时，首页错误提示在**开始诊断**旁提供**更换出口**，地区失败时还提供**改用默认出口并重连**。
Voidline 不会自行改用其他国家。
最近使用记录只保存在本机，清除应用数据时一并清除，也不会导出。

### 按国家

选择国家时使用 Smart 选点。可以搜索本地名称、英文名或两位地区码。列表合并所有可用来源，按各来源独立去重后的节点总数从高到低排列。计数覆盖全部合格节点，不受分页和每轮尝试次数影响。

| 来源 | 计数方式 |
| --- | --- |
| 内置 IPv6 | 本地物理网络有 IPv6 且账号支持时，美国、德国、芬兰、荷兰、英国和马来西亚各计 1 个。 |
| Proton VPN | 合并所有就绪账号，按逻辑服务器 ID 去重。建连时重新检查所用账号的权限。 |
| VPN Gate | 按公网 IP 去重，排除配置不受支持或已确认失败的节点。镜像池优先使用过去 24 小时内验证通过的节点，测试过期或暂无结果的节点仍计入候选。 |
| Tor | 内置 Tor 网络通常有出口中继的每个国家计 1 个；实际中继在连接时选择。无需账号或下载。 |

在地区页首次使用 VPN Gate 时，需手动下载列表。已有目录后，打开地区页时若缓存超过 1 小时就会自动刷新。连接时若目标地区没有合格节点，也会尝试通过 WARP 刷新已有目录。镜像无法提供有效目录时，会尝试读取 [VPN Gate 官方 CSV](VPN_GATE.md#directory-and-saved-configuration)。

Smart 同时启动所有可用来源。即使最后由其他来源胜出，也可能已联系 Proton VPN 和 VPN Gate 志愿者节点。
首页和设置页会显示本轮进度，建连后显示胜出来源的类型，例如**经 Proton VPN 建立**。对外只提供来源类型和国家代码，不包含节点地址、名称、标识或账号。
每个来源同时最多尝试一个节点。整轮最多 5 个候选、120 秒，每次最多 40 秒；
Tor 辅助节点可使用本轮剩余时间（最长 120 秒）完成引导与指定国家电路。
同一时刻通过或争用剩余名额时，按内置 IPv6、Proton VPN、VPN Gate、Tor 的顺序处理。
内置 IPv6 仅供 Smart 建立临时 WARP 会话，原有长期端点设置保持不变。
Tor 辅助节点通过所选国家的 Tor 出口建立临时 WARP H2 CONNECT-IP 连接，用于目标 H3 握手。
目标连接迁回本机网络后，临时连接随即关闭。后台 Tor 客户端可以继续待命，应用流量直接通过 WARP 传输。

WARP 端点设为自动时，每次建立临时 H2 连接最多尝试 3 个符合账号类型的不同 IPv4 端点。
每次重试都会请求新的 Tor 电路，包括刷新公钥后的重试。公钥不匹配的连接立即关闭，
其他候选必须独立通过公钥校验和身份认证才能使用。固定端点仍使用原配置地址。
身份认证或套接字保护失败会终止当前搜索。

最先完成迁移的会话胜出。完成迁移是指 Cloudflare 已确认收到从你的网络直接发出的完整大小数据包。
Voidline 关闭本次建连使用的辅助通道，取消其余尝试并等待清理完成，随后立即放行 WARP 流量。

国家在会话运行期间核验。以日本为例，Cloudflare 的 trace 接口需返回 WARP 已启用且 `loc=JP`。
查询地址为 `1.1.1.1`，WARP 没有 IPv4 时改用 `2606:4700:4700::1111`。查询失败时，几秒内再重复两次。结果分三种：

- **国家相符：**记入**最近使用**。
- **是其他国家：**与普通重连一样暂停流量，跳过该节点开始新一轮。得到结果前（通常一两秒内），流量可能从其他国家的 WARP 出口离开，
  但不会离开 WARP。
- **没有结果，或结果不含国家：**会话继续运行。

出口不符的节点计入 5 个候选名额，用完后停止连接。重连后公网 IP 可能变化，不同网站对地区的判断也可能不同：首页显示 Cloudflare 报告的国家。

### 指定节点

直接选择辅助节点，无需选择国家。Voidline 通过辅助链查询该节点的实际出口地区。查询失败时显示**地区未知**，继续迁移。
迁移完成后会话立即承载流量，不限制出口国家。**首页**与 WARP 直连和 Smart 模式一样，显示实测的 WARP 出口国家和国旗。
辅助节点的地区可能与最终出口不同，可在**代理 → WARP 出口地区**页面查看**辅助节点地区（建连时）**。

| 来源 | 使用条件 |
| --- | --- |
| VPN Gate | 从公开目录或收藏中指定一个节点。通过临时 MASQUE 连接该节点。 |
| Proton VPN | 选择一个账号并指定服务器，或选“自动”在该账号可用的所有国家中选服。仅通过临时 MASQUE 连接，保留长期链式代理的选服偏好。 |
| OpenVPN 或 WireGuard | 选择已导入的配置。隧道要能承载到 WARP 端点的 UDP 流量。WireGuard 的允许地址范围需要覆盖该端点。 |
| SOCKS5 | 要求支持 UDP ASSOCIATE，且 TCP 控制连接可用。如果代理拒绝地区查询所需的 TCP CONNECT，可能显示地区未知。SOCKS5 用户名和密码认证会在 SOCKS 链路上明文发送凭据。 |
| Tor | 可选择**自动**或某个 Tor 出口国家。Tor 辅助节点始终通过 WARP 连接，不提供直连选项。 |

120 秒内最多对原选择重试一次。Tor 可使用本轮剩余时间完成引导和电路建立。
如果提前失败，重试仍共用本轮的截止时间。节点已删除、配置已变化或无法连接时，请检查并重新选择。

自定义节点默认通过 MASQUE 连接。选择 **直连此节点** 后，对方能看到本机网络的来源地址。
局域网设备请填写具体 IP。本机其他程序提供的 SOCKS5 请填写 `localhost` 和监听端口，并开启直连。
该程序需有独立可用的上游。Voidline 会拒绝指向自身监听端口的连接，也不会为此增加应用绕过规则。
通过 MASQUE 连接失败时不会自动改成直连。

### 生效范围与恢复

- 已启用的 VPN/TUN、SOCKS5、HTTP 共用同一条 WARP 会话。系统代理继续使用 HTTP 入口。
  原有直连、按地区直连、分应用绕过、局域网访问和拒绝规则继续生效。只有应走 WARP 的流量需要等待新会话。
  整机断网保护取决于系统和断网保护设置。
- WARP Free、WARP+ 和 Zero Trust 均沿用当前账号及其端点。组织策略可能限制出口或阻止核验。
  组织私网、私有 DNS 和 Mesh 入站仅交给目标会话。
- 运行时临时使用单条 MASQUE HTTP/3 CONNECT-IP。若已保存的代理端解析仅适用于 L4，确认页会同时提示临时改用隧道内远程解析。
  若原来的 CONNECT-IP 设置依赖链式代理提供解析，关闭地区模式时会改为通过 WARP 解析，不会恢复该代理。
- 在**配置**中编辑[场景](SCENARIOS.md)，可保存 Smart 的目标地区，或手动辅助节点引用和适用的直连选项。
  场景不保存实测地区或 Smart 自动选中的节点，应用场景保留全局入口开关。
- 换网时暂停 WARP 转发。如果 Wi-Fi 已断开而蜂窝网络尚未就绪，Voidline 会等待网络恢复，期间不消耗辅助节点尝试次数。
  网络就绪后优先迁移原 H3 会话。迁移成功后，清除上一次出口国家的核验结果，恢复流量并重新查询出口。
  Smart 发现出口已在其他国家时开始新一轮。手动模式保留建连时的辅助节点位置。查询未能确定出口国家时，出口国家保持未知。
  迁移失败、原会话丢失时重新执行完整流程，手动模式重新测量同一辅助节点。主动断开会取消恢复。本轮耗尽后需手动重新连接。
