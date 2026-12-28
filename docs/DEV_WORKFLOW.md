# Voidline development on GitHub Actions / 云端开发流程

Edit source files locally, use Git for version control, and use GitHub Actions
for every project command. The only workstation tools needed are an editor and
Git. Bash and an authenticated GitHub CLI are optional for remote orchestration.

本地只读写源码、测试、文档和工作流，查看 Git 差异、提交推送、管理 PR、调度和查看云端任务。
依赖解析、代码生成、格式化、语法检查、测试、调试、预览、编译、构建与打包都在 GitHub Actions 执行。
无需安装本地 SDK，也不在本机运行项目、检查脚本或生成的安装包。
缺少验证步骤时，在同一开发分支修改或新增工作流，推送后查看该提交的结果。
不要提交密钥、运行日志、SDK、编译缓存或安装包。

## Git workflow / 分支、提交和 PR

1. 先用 `git status --short --branch` 确认工作区，用 `git remote get-url origin` 确认目标仓库。
   保留已有工作，在 `origin/main` 最新提交上建立短期分支。依赖更新也以默认分支为目标。
   `upstream` 仅供对照上游代码。

   ```shell
   git fetch origin
   git switch --no-track -c feat/example origin/main
   ```

2. 一个分支解决一个主题。按范围选择 `feat/`、`fix/`、`ci/`、`docs/` 或 `chore/` 等前缀。
   只暂存相关文件，使用 [Conventional Commits](../CONTRIBUTING.md#branches-commits-and-pull-requests)。
   每次推送后从 GitHub Actions 查看该提交的任务。

   ```shell
   git diff
   git add -- <paths>
   git diff --cached
   git commit -m "feat(ui): describe the change"
   git push --set-upstream origin HEAD
   bash tool/cloud.sh status
   ```

3. 在 `origin` 开 PR，按模板记录改动范围、验证结果和未验证项。迭代时可以用草稿，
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

同分支连续推送会取消旧任务。已有非草稿 PR 时优先执行 PR 套件，推送任务会省略重复检查。
草稿 PR 的分支推送仍做快速检查。Dependabot 分支依靠 PR 检查。
无法取得比较基线时，Dev 会警告并扩大自动任务范围，差异检查记作未运行。

`Dev / gate` 只汇总非草稿 PR。选择性调试或单平台成功只覆盖所选任务。
若要求 `CI / gate` 或 `Build / gate`，合并前必须对同一提交分别调度完整 CI 和完整 Build。
[GitHub 治理说明](GITHUB_GOVERNANCE.md) 列出规则目标，实际保护以仓库设置为准。

### Dispatch and status / 调度和状态

在 GitHub **Actions → Dev → Run workflow** 选择已推送的分支，或使用以下命令。
每行是一个独立操作，按需选择。

```shell
bash tool/cloud.sh status
bash tool/cloud.sh dev tooling=true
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
bash tool/cloud.sh dev update_android_lock=true
bash tool/cloud.sh dev update_goldens=true
```

Review `rust-format-patch`, `dart-format-patch`, lockfile changes and refreshed
goldens before adding the intended source changes to Git. A clean formatting
run produces no patch. Dev keeps debug artifacts for three days and maintenance
artifacts for seven days. Signed releases use a separate workflow and do not
consume development build caches.

If GitHub cancels the ARM64 DMG fixture and connector jobs before assigning a
runner, a maintainer can set the repository Actions variable `CI_MACOS_ARM64` to
`macos-26` for a subsequent run. Remove it to return to `macos-15`. This changes
the hosted image and leaves the runner quota, signing and golden baselines intact.
