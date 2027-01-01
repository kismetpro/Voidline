# Voidline development on GitHub Actions / 云端开发流程

Edit source files locally, use Git for version control, and use GitHub Actions
for every project command. The only workstation tools needed are an editor and
Git. Bash and an authenticated GitHub CLI are optional for remote orchestration.

本地只读写源码、测试、文档和工作流，查看 Git 差异、提交推送、管理 PR、调度和查看云端任务。
依赖解析、代码生成、格式化、语法检查、测试、调试、预览、编译、构建与打包都在 GitHub Actions 执行。
无需安装本地 SDK，也不在本机运行项目、检查脚本或生成的安装包。
缺少验证步骤时，在同一开发分支修改或新增工作流。连续开发期间只推送，集中调试时再查看结果。
不要提交密钥、运行日志、SDK、编译缓存或安装包。

## Continuous development / 多功能连续开发

Use one `batch/<topic>` branch for a series of changes. Commit and push each
feature, UI adjustment, removal or fix immediately. Keep any PR in draft
until the batch is ready for integrated testing. Pushes run independently.
Review the batch history and open the ready PR when the debugging phase begins.

1. 新批次从最新的 `origin/main` 建立 `batch/<主题>`。若依赖待合并的自动化分支，
   从已包含该工作流的提交建立分支，记录依赖和起点。批次中途沿用同一个分支。
2. 每项 UI 调整、缺陷修复、功能增加或移除各自提交，立即推送。开发阶段保留分支或草稿 PR。
   推送后直接继续下一项，不手动调度、查看、等待或重跑检查，也不因失败中断开发。
3. 收到“可以调试了”再查看报告，按失败步骤分组，先处理多个提交重复出现的原因。
   核对当前代码是否仍有问题，补齐未覆盖的必要检查。历史失败可能已由后续提交解决。
4. 在原分支提交修复并开正式 PR，或把草稿转为待审核。正式批次 PR 自动运行整批回归。
   后续推送会更新集成检查，合并前确认最新提交上的适用检查和审核意见。

~~~shell
git fetch origin
git switch --no-track -c batch/desktop origin/main
git rev-parse HEAD

# Repeat after each independent change
git add -- <paths>
git diff --cached
git commit -m "fix(ui): keep the selected profile visible"
git push --set-upstream origin HEAD
~~~

### Automatic tasks / 自动任务

| 阶段 | GitHub Actions 自动执行的内容 |
| --- | --- |
| 每次批次推送 | Dev 按推送差异选择任务。检查仓库策略、工作流、脚本及改动文件。不同推送独立运行，保留各次结果。 |
| Rust | 格式、Clippy、工作区测试、Linux 调试程序与编译耗时报告。 |
| Rust 独立测试 | 修改 quiche、smoltcp 或 netstack 的源码、清单或锁文件时，Dev 另用已提交的锁执行对应测试。smoltcp 或 humantime 兼容层变动也会触发 netstack 测试。 |
| Flutter | 分析、四组组件测试、Linux 截图对比、预览截图与调试包。Windows 原生代码或共享依赖变动时，分别用主锁对比 Windows 截图、用 Windows 专用锁编译调试版并运行桌面集成测试。 |
| Android | 宿主单元测试和静态检查与 ARM64 调试 APK 并行运行。Rust JNI 改动也会触发 Rust 任务。 |
| macOS | 修改原生客户端、维护工具或 Swift 测试时，在 macOS 26 的 ARM64 和 Intel 主机上验证托盘、窗口恢复、网络状态转换和更新回滚。测试只用临时文件和内存数据。 |
| 同仓库正式批次 PR | Dev、PR Check、CodeQL 和 [Batch regression](../.github/workflows/batch.yml)。后者复用 CI（含 Linux 打包和 macOS DMG 验证）及 Windows、Android Build，汇总到 `Batch / gate`。 |

按每次 push 的最终 SHA 记录运行。一次推送包含多个提交时，中间提交可能没有单独的运行。
提交频繁时，GitHub 会根据运行器容量排队。调试包只保存在 Actions，不自动发布、部署或使用正式签名密钥。

根目录的 [.env.example](../.env.example) 只列出空的签名变量名。本地需要测试配置时，用
`install -m 600 .env.example .env` 创建新文件，已有 `.env` 时保留原文件。
`.env` 由 Git 忽略，应用和调试构建均不自动加载它。正式签名材料只在
[发布维护流程](RELEASE.md#signing-inputs) 中从加密备份导入 GitHub。

GitHub 推送保护会在接收提交时检查支持的密钥类型。Dev 和 CI 在推送后用
[Gitleaks](../.github/actions/scan-credentials/action.yml) 扫描新增提交，已有正式 PR 的批次由
PR Check 扫描整条分支。即使在后续提交中删除内容，之前的提交仍在扫描范围内。
需要复核历史时，在 Dev 选择 `scan_history=true`，扫描完整检出中所有分支和标签可达的提交。
历史扫描列出扫描范围、命中总数以及每项的规则、提交、路径和行号。推送与 PR 日志限前 50 项。
临时报告随步骤结束删除。手动历史扫描通过
[复核记录](../.github/actions/scan-credentials/reviewed-history.txt) 识别已核实的历史测试数据、
早期临时签名配置和误报。每项限定到完整提交 SHA、文件、规则和行号。
推送和 PR 对同一路径的新提交执行完整规则。
仓库策略还会检查 Git 索引中的私密文件和空模板。真实凭据一旦推送，请立即按
[安全报告流程](../SECURITY.md) 私下通知维护者，撤销暴露的凭据并核查历史记录。

### Batch history / 集中排查

在相关 Dev 或 Batch regression 运行的 **Summary → Batch history** 查看失败任务和步骤。
表格会标出每个失败步骤在批次中首次出现的提交、重复次数和全部任务链接，帮助先处理跨多个提交重复出现的问题。
按时间核对首次出现和后续重复的提交，点任务链接看具体日志。产物
`batch-<源提交 SHA>-<运行次数>` 保留 30 天，包含 `history.md` 和 `history.json`。
报告收集批次基线、源提交、任务状态、步骤名和链接，不复制日志。
`history.json` 还包含可供脚本消费的 `failure_groups`，其中记录首次提交、最新提交和出现次数。
它不能替代合并检查。

范围为目标分支之外的源提交，按仓库、分支和 SHA 匹配最近 500 条运行记录。
最多展开最近 20 条失败运行和本次运行的任务。并发运行可能晚于报告完成，
没有匹配记录不表示通过。进入调试阶段后可用 `bash tool/cloud.sh dev tooling=true`
刷新报告，也可以直接核对对应的运行。以最新源提交和 PR 实测合并提交为准。

## Git workflow / 分支、提交和 PR

1. 先用 `git status --short --branch` 确认工作区，用 `git remote get-url origin` 确认目标仓库。
   保留已有工作，在 `origin/main` 最新提交上建立短期分支。依赖更新也以默认分支为目标。
   `upstream` 仅供对照上游代码。

   ```shell
   git fetch origin
   git switch --no-track -c feat/example origin/main
   ```

2. 多功能连续开发使用上面的 `batch/` 流程。单项工作按范围选择 `feat/`、`fix/`、`ci/`、`docs/` 或 `chore/` 等前缀。
   只暂存相关文件，使用 [Conventional Commits](../CONTRIBUTING.md#branches-commits-and-pull-requests)。

   ```shell
   git diff
   git add -- <paths>
   git diff --cached
   git commit -m "feat(ui): describe the change"
   git push --set-upstream origin HEAD
   ```

3. 集中调试时在 `origin` 开 PR，按模板记录改动范围、验证结果和未验证项。迭代时可以用草稿，
   准备好后转为非草稿。修复失败时在原分支追加提交。主线有新提交时先同步再复查，
   避免强推共享历史。

   ```shell
   gh pr create -R kismetpro/Voidline --base main --head "$(git branch --show-current)"
   gh pr checks <number> -R kismetpro/Voidline --watch
   ```

4. 确认 PR 的最新源提交、测试合并提交、审核和所有适用的检查。获准合并后使用 squash，
   将合并操作绑定到已核对的源提交。不要直接推送 `main`。合并后单独核对新的 `main` SHA
   和对应的 CI、CodeQL 结果。不要复用 PR 上的状态来宣布主线通过。

   ```shell
   gh pr merge <number> -R kismetpro/Voidline --squash --match-head-commit "$(git rev-parse HEAD)"
   git switch main
   git pull --ff-only origin main
   bash tool/cloud.sh status
   ```

## Cloud checks and debug builds / 云端编译与调试

| 触发方式 | 执行内容 |
| --- | --- |
| 推送普通开发分支 | Dev 检查提交差异、Python、JSON、YAML、仓库策略和工具。Rust 改动跑 Clippy，界面改动做分析和 Linux 预览，Android 改动编译 ARM64 调试 APK。 |
| 非草稿 PR → `main` 或 `dev` | `Dev / gate` 汇总策略、Rust 格式与 Clippy、Rust 测试、Flutter 分析、四组组件测试、Linux 和 Windows 截图对比、Linux 预览，以及按需执行的 Android 宿主测试。`PR Check / gate` 检查标题、仓库策略和工作流。CodeQL 单独运行。 |
| 手动 Dev | 不选任务时运行完整 Dev 基础套件。指定任务只运行选择项，允许组合。 |
| 手动 CI 或 Build | CI 执行跨平台检查。Build 支持单平台编译，完整编译选择 `platform=all`。 |
| 推送 `main`、`dev` 或 `release/**` | CI 和 CodeQL 自动运行。只有可核对的同一 SHA 的 `dev` 推送结果才允许复用。 |

普通开发分支连续推送会取消旧任务，`batch/` 分支的独立推送保留历史任务。
已有非草稿 PR 时优先执行 PR 套件，推送任务会省略重复检查。
草稿 PR 的分支推送仍做快速检查。Dependabot 分支依靠 PR 检查。
无法取得比较基线时，Dev 会警告并扩大自动任务范围，差异检查记作未运行。

`Dev / gate` 只汇总非草稿 PR。选择性调试或单平台成功只覆盖所选任务。
若要求 `CI / gate` 或 `Build / gate`，合并前必须对同一提交分别调度完整 CI 和完整 Build。
[GitHub 治理说明](GITHUB_GOVERNANCE.md) 列出规则目标，实际保护以仓库设置为准。

### Dispatch and status / 调度和状态

进入调试阶段后，在 GitHub **Actions → Dev → Run workflow** 选择已推送的分支，或使用以下命令。
每行是一个独立操作，按需选择。

```shell
bash tool/cloud.sh status
bash tool/cloud.sh dev tooling=true
bash tool/cloud.sh dev scan_history=true
bash tool/cloud.sh dev rust=check
bash tool/cloud.sh dev rust=test focus=voidline-core
bash tool/cloud.sh dev analyze_dart=true test_dart=true
bash tool/cloud.sh dev test_dart=true focus=test/app_test.dart
bash tool/cloud.sh dev cloud_build=true
bash tool/cloud.sh dev android=arm64-v8a
bash tool/cloud.sh dev android=host
bash tool/cloud.sh build platform=linux
bash tool/cloud.sh build platform=all
bash tool/cloud.sh ci
```

`status` lists runs for the current branch and committed HEAD without dispatching.
It never includes uncommitted edits. Use `gh pr checks` for PR checks and the Dev
gate summary for the tested merge SHA. A dispatch requires a clean tree and a
matching branch on `origin`. The helper verifies the returned run ID against the
repository, branch, event and commit before following it. Stopping the watcher
leaves the hosted run active.

- `tooling=true` selects repository policy, changed sources, workflow lint, Ruff,
  ShellCheck and fast tooling tests. On a topic branch it compares with the
  default branch. On the default branch it uses the previous commit.
- `rust` accepts `check`, `clippy`, `test`, `build` and `format`. Use `focus`
  with one Rust package or one Flutter test file and only one test type.
  `rust=test focus=voidline-engine` runs the Linux package tests and a parallel
  macOS job for isolated Agent, provider, IPC, parity, logging, Unix TUN and
  VPN Gate fixtures.
- `cloud_build=true` runs a Rust debug build and Linux preview in parallel.
  Inspect `rust-debug-linux-x64` for helpers and compiler timings and
  `linux-preview` for a screenshot, process log and debug bundle. The hosted
  Xvfb preview uses a simulated engine. It provides no live VPN evidence.
- `android=host` runs Kotlin checks, unit tests and lint. Choose `arm64-v8a`,
  `armeabi-v7a` or `x86_64` for an isolated debug APK with a disposable key and
  application ID `io.github.kismetpro.voidline.preview`. Do not publish it.
- Build accepts `android`, `linux`, `windows` or `all`. Real network tests,
  device registration, signing and publishing each require separate scope.

### Debugging and evidence / 排错与结果核对

记录仓库、分支、完整 SHA、运行链接、任务范围和结果。分别列出通过、失败、运行中、
已取消、跳过和未运行的检查。首次失败先看对应步骤的日志。改了代码就推送新提交，
只有临时基础设施问题才在原提交重跑。工作流缺少所需信息时，加入有范围限制的测试、
脱敏日志或短期保留的调试产物。不要向 PR 注入签名凭据或开放远程终端。

```shell
gh run view <run-id> -R kismetpro/Voidline --json headSha,headBranch,event,status,conclusion,jobs
gh run view <run-id> -R kismetpro/Voidline --log-failed
gh run rerun <run-id> -R kismetpro/Voidline --failed
```

### Maintenance and artifacts / 云端维护与产物

```shell
bash tool/cloud.sh dev rust=format
bash tool/cloud.sh dev format_dart=true
bash tool/cloud.sh dev update_pub_lock=true
bash tool/cloud.sh dev upgrade_dependencies=true
bash tool/cloud.sh dev prepare_patch_release=true
bash tool/cloud.sh dev update_android_lock=true
bash tool/cloud.sh dev update_goldens=true
```

Use `upgrade_dependencies=true` to refresh compatible versions under the current
manifest constraints. Dev resolves five Cargo locks and both Flutter locks
independently. Batch pushes that change a Cargo root manifest also prepare
its own candidate. Changes to `tool/check_cargo_upgrade.py` exercise all five
Cargo upgrades. The PR checks always use the committed locks.

On batch pushes, `Test committed lock` checks each affected standalone
manifest with `cargo metadata --locked` and runs the same suite as CI.
It runs independently of candidate generation so a newer resolution cannot
hide a stale or incompatible checked-in lock.

Dev checks the path patches in each graph, including the netstack's local
smoltcp dependency. The workspace candidate must compile and pass the core
library tests. Each standalone candidate runs the same suite as CI, including
quiche's optional qlog tests. The local boring-sys suite builds with
`pq-experimental` and creates a TLS context without network access.
The application SBOM uses the workspace lock. The OSV tooling scan requires
a package inventory for each standalone lock and evaluates those packages
independently of the application's Cargo feature selection.

The Cargo log lists newer versions outside the resolved set and the manifest requirements
of packages that depend on RSA, boring-sys, derive-deftly, generic-array,
paste or humantime.
It queries published transport crates from the runner's temporary directory
so Cargo can report current releases independently of the workspace lock.
Each Flutter job uses its pinned SDK and runs
`pub outdated` with its own SDK and lockfile to distinguish resolvable versions
from the latest published releases. Each changed
lockfile produces a reviewable patch in `dependencies-cargo`, `dependencies-quiche`,
`dependencies-smoltcp`, `dependencies-netstack`, `dependencies-boring-sys`, `dependencies-flutter` or
`dependencies-windows`. Check the run's source SHA before applying each patch.

#### Arti and the outstanding RSA advisory

The workspace still locks `rsa 0.9.10`, which is affected by
[RUSTSEC-2023-0071](https://rustsec.org/advisories/RUSTSEC-2023-0071.html).
The advisory covers a timing side channel in private-key operations. The
lock alone cannot establish whether those operations are reachable.
Turning off Tor warmup leaves the dependency in the application.

[tor-llcrypto 0.49.0](https://docs.rs/crate/tor-llcrypto/0.49.0/source/Cargo.toml)
and [tor-key-forge 0.49.0](https://docs.rs/crate/tor-key-forge/0.49.0/source/Cargo.toml)
require `rsa ^0.9.10`. The optional RSA dependency of
[ssh-key-fork-arti 0.6.7](https://docs.rs/crate/ssh-key-fork-arti/0.6.7/source/Cargo.toml)
requires `^0.9`. None accepts the first patched stable release, `0.10.0`.
The Cargo checks report the remaining consumers and reject new uses of the
affected release. The OSV scan still includes the advisory.

When the upstream requirements change, update the Arti pins together in
the [transport manifest](../crates/voidline-transport/Cargo.toml) and review
the resolved lock. Check for remaining older copies even if a patched
version appears. Remove the legacy consumer list once the last copy is gone.

#### Android toolchain candidates

The manual Dev task `upgrade_dependencies=true` also evaluates two Android
upgrades in separate checkouts. Both generate the wrapper with the verified
[Gradle 9.9.4 distribution](https://gradle.org/release-checksums/#9.9.4)
and check the wrapper JAR against its own published digest.
`dependencies-android-gradle` keeps the current Android Gradle plugin.
`dependencies-android-gradle-agp` also tries AGP 9.5.3. These versions exceed
the [fully supported range for Kotlin 2.5.0](https://kotlinlang.org/docs/gradle-configure-project.html#gradle).
Choose at most one patch. Each includes its generated locks and verification
metadata alongside the wrapper and plugin changes. Check the new checksums
against the publishers before committing. Existing checksums and the
verification policy must remain intact. Strict host checks and an all-ABI
debug build precede each candidate upload. Run the full Android regression
before accepting a toolchain change.

`update_android_lock=true` refreshes only the checked-in toolchain and
retains the separate lock and metadata artifacts for diagnosis. Selecting
both maintenance inputs keeps these outputs separate from the two upgrades.
Push and PR builds use the checked-in Gradle files.

#### Windows Flutter candidates

The Dev Windows matrix uses the primary SDK and Pub lock for reviewed images.
The second job selects the Windows recipe's framework and lock, checks the
framework's engine revision, then builds a debug GUI and runs the offline
shell and Proton policy fixtures. It uses the stock SDK. The full Windows build separately
checks the patched DLL and both target architectures.

While the Windows engine uses Flutter 3.44.7, Dev also prepares a separate
`dependencies-windows-flutter` patch for 3.50.4. A batch push that changes
the preparation script, candidate patches, shared timer test patch or primary
Pub lock selects this job. It checks the new engine sources against the
reviewed timer fixture, applies the proposed diff in the runner checkout and
compiles the Windows GUI with the stock SDK. Review the engine recipe, Windows
Pub lock and all three Windows workflow pins together. The patch supersedes
the old SDK's `dependencies-windows` patch. Shipping the new engine still
requires trusted x64 and ARM64 builds and verification of the staged DLLs
as described in [Windows engine integration](FLUTTER_WINDOWS_TIMER.md#windows-engine-integration).

#### Rust compatibility dependencies

The workspace uses [local compatibility exports](../crates/paste-compat/src/lib.rs)
for crates that still import `paste`. [Pastey 0.2.4](https://crates.io/crates/pastey/0.2.4)
provides the macros and is listed in [RUSTSEC-2024-0436](https://rustsec.org/advisories/RUSTSEC-2024-0436.html).
The standalone netstack no longer needs this adapter after the netlink
upgrade. Both graphs reject registry copies of `paste`. The workspace
also verifies the pastey checksum. Remove its patch when Arti and its
helpers finish migrating.

The [Jiff adapter](../crates/humantime-compat/src/lib.rs) supplies only the
time APIs used by Arti 0.49, humantime-serde and console-subscriber. It
replaces the [unmaintained humantime release](https://rustsec.org/advisories/RUSTSEC-2026-0542.html).
It reads legacy fixed-length months, years and UTC dates. Durations can
serialize as hours even when the original value used days. The Arti
configuration round-trip test requires no client or network. Recheck these
APIs when updating the consumers and remove the patch once they migrate.

#### Release preparation and retained artifacts

Run `prepare_patch_release=true` on the reviewed dependency baseline. The
`workspace-version` artifact contains a patch for Cargo.toml and Cargo.lock
with the next stable patch version. Review it alongside the matching Flutter
build number, catalog versions and workflow tags before committing the update.

Review `rust-format-patch`, `dart-format-patch`, lockfile changes and refreshed
goldens before adding the intended source changes to Git. A clean formatting
run produces no patch. After a failed Rust lint on a push or dispatch, Dev
also collects available `clippy-suggestions` in the temporary checkout. The
original lint failure still blocks the run. Review each suggestion before
applying it. Dev keeps debug artifacts for three days and maintenance
artifacts for seven days. Signed releases use a separate workflow and do not
consume development build caches.

macOS jobs use `macos-26` and `macos-26-intel` by default. The deployment
target remains macOS 13. CI records the native architecture, Xcode, SDK
and Swift versions before exercising the Swift fixtures on each host.
If GitHub cancels the ARM64 DMG fixture and connector jobs before assigning a
runner, a maintainer can set the repository Actions variable `CI_MACOS_ARM64`
to `macos-15` for those two jobs. Remove it to restore the default. Release
jobs always use the specified macOS 26 images.
