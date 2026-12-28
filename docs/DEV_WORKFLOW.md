# Voidline cloud-first development workflow

This repository is developed with a **small local footprint** and **GitHub
Actions for Rust and Flutter compilation**. Do not install full Rust or Flutter
toolchains or run full Cargo builds on a storage-constrained workstation.

本仓库采用“本地轻量修改 + 云端编译调试”的开发模式。不要在磁盘紧张的开发机上
安装完整 Rust/Flutter 工具链或执行全量 Cargo 编译。

## Local loop / 本地开发

Optional local checks (no SDK required):

```shell
python3 tool/dev_local.py
```

The helper checks repository policy, embedded-source notices, changed Python /
JSON / YAML syntax, and whitespace against `origin/main`. It never invokes Cargo
or Flutter. Optional fast tooling tests:

```shell
python3 -m unittest discover -s tool -p "test_dev_local.py" -v
```

Do not run these locally unless you intentionally accept the disk cost:

- `cargo build`, `cargo test`, `cargo clippy`, or `tool/dev.sh check rust`
- `flutter build`, `flutter test`, `flutter pub get`, or `tool/dev.sh preview`
- platform packaging or installer builds

If an ignored `target/` or `apps/voidline_gui/build/` directory is ever created,
remove it with `cargo clean` / `rm -rf apps/voidline_gui/build` before it fills the
disk. Never commit build outputs, SDKs, `.toolchains/`, or `local.properties`.

## Cloud checks and debug builds / 云端编译与调试

日常只需要 Git 和编辑器。首次将工作流合入默认分支后，推送开发分支即可在 GitHub
的 **Actions → Dev** 看检查、日志和产物。使用网页的 **Run workflow** 时，务必选中
已推送的分支；未提交的内容不会上传。可选的命令行入口需要 Bash 和已登录的新版
GitHub CLI，不需要本地 SDK，也不会替你提交、推送或更改分支。

| 触发方式 | 执行内容 |
| --- | --- |
| 推送普通开发分支 | 检查仓库与工具；Rust 改动跑 Clippy，界面改动做分析并启动 Linux 预览，Android 改动编译 ARM64 调试 APK。未知路径或无法比较时扩大检查范围。 |
| 非草稿 PR → `main` 或 `dev` | 完整 Dev：Rust 格式、Clippy、测试；Flutter 分析、四组单元/组件测试、Linux 和 Windows 截图对比、Linux 预览。涉及 Android 时增加宿主测试。PR Check 负责标题、链接和工作流检查。 |
| 手动 Dev | 不勾选任务时运行完整 Dev 基础套件。指定任务只运行选择项，允许组合，不必等待无关平台。 |
| 推送 `main`、`dev` 或 `release/**` | 完整 CI 和 CodeQL；只有相同提交已通过可验证的 dev 检查时才允许复用。Dev 或按平台编译不能替代 CI 门禁。 |

同一开发分支的连续推送会取消旧任务。有活跃 PR 时用 PR 套件代替重复的推送检查；
草稿 PR 仍可在分支推送时快速检查。Dependabot 分支不运行推送版 Dev。

### One-command dispatch / 一条命令运行并跟踪

```shell
# After committing and pushing the current branch:
bash tool/cloud.sh dev rust=check
bash tool/cloud.sh dev rust=test focus=voidline-core
bash tool/cloud.sh dev analyze_dart=true test_dart=true
bash tool/cloud.sh dev test_dart=true focus=test/app_test.dart
bash tool/cloud.sh dev cloud_build=true
bash tool/cloud.sh dev android=arm64-v8a
bash tool/cloud.sh dev android=host
bash tool/cloud.sh build platform=linux
bash tool/cloud.sh ci
```

The helper targets the GitHub repository in `origin`, not the upstream fork. It
requires a clean tree and matching remote HEAD. It follows the dispatch URL,
prints the artifact command and fetches failed logs on error. It never guesses
which run is yours by listing the latest run. Stopping the watcher does not cancel
cloud execution. Use the Actions page to cancel, inspect timings or rerun failed jobs.

- `rust`: `check`, `clippy`, `test`, `build`. The optional `focus` takes one Rust package
  or one relative Flutter test path; choose just one test type when using it.
- `cloud_build=true` runs the Rust debug build and Linux UI preview in parallel.
  Download `rust-debug-linux-x64` for the helpers and Cargo timing report, or
  `linux-preview` for the screenshot, process log and runnable `preview.tar.gz`.
  The preview runs on Xvfb using a simulated engine, not a live VPN. Normal
  preview checks upload only the screenshot and log. Extract the tarball on a
  compatible Linux x64 desktop and run `./bundle/voidline_ui_preview`.
- `android=host` runs Kotlin checks, Android unit tests and lint. Use `arm64-v8a`,
  `armeabi-v7a` or `x86_64` for a single-ABI debug APK. The build checks the
  JNI library, signature and separate `io.github.kismetpro.voidline.preview` ID.
  The disposable debug key can change on each runner; uninstall only the preview
  app if an older debug signature conflicts. Do not publish these artifacts.
- Manual **Build** accepts `platform=android`, `linux`, `windows` or `all` (default).
  Single-platform runs check only their requested outputs. Only the default
  complete build reports `Build / gate`. Network acceptance remains opt-in.

### Maintenance and artifacts / 云端维护与产物

```shell
bash tool/cloud.sh dev update_pub_lock=true
bash tool/cloud.sh dev update_android_lock=true
bash tool/cloud.sh dev format_dart=true
bash tool/cloud.sh dev update_goldens=true

# Direct CLI equivalent for this fork, including review/download examples:
gh workflow run dev.yml -R kismetpro/Voidline --ref <branch> -f android=arm64-v8a
gh run view <run-id> -R kismetpro/Voidline --log-failed
gh run download <run-id> -R kismetpro/Voidline -n android-debug-arm64-v8a -D /tmp/voidline-apk
gh run download <run-id> -R kismetpro/Voidline -n goldens-linux -D /tmp/voidline-goldens/linux
gh run download <run-id> -R kismetpro/Voidline -n goldens-windows -D /tmp/voidline-goldens/windows
```

Review generated lockfiles, patches and all three platform golden sets before
committing. A clean formatting run succeeds without a patch. Dev keeps debug
artifacts for three days and golden or maintenance artifacts for seven days.

Non-release jobs reuse pinned Rust dependencies by platform and task, Flutter
SDK downloads by OS/architecture and verified revision, hosted Pub files by
lockfile, and Gradle downloads/build cache by dependency inputs. Cache misses
still run normal locked builds. The signed release jobs do not consume these
caches. No hosted command opens a remote shell or uploads signing material.

Compare the same task on the same runner class in **Actions → Jobs**. Separate
queue time from execution time, compare cold and warm runs, and use the longest
parallel job rather than the sum. More parallel jobs can use more runner minutes.

If GitHub cancels the ARM64 DMG fixture and connector jobs before assigning a
runner, a maintainer can set the repository Actions variable `CI_MACOS_ARM64` to
`macos-26` for a subsequent run. Remove it to return to `macos-15`. This changes
the hosted image, not the runner quota; it does not affect signing or golden
baselines. Other values cannot select a custom runner.

## Git workflow / Git 工作流

1. Sync `main`: `git switch main && git pull --ff-only`.
2. Create a topic branch: `git switch -c feat/<topic>` (or `fix/`, `chore/`,
   `docs/`, `ci/`).
3. Edit locally and optionally run `python3 tool/dev_local.py`.
4. Commit with a Conventional Commit message, push, and open a PR:
   ```shell
   git add <files>
   git commit -m "feat(ui): ..."
   git push -u origin HEAD
   gh pr create -R kismetpro/Voidline --fill
   ```
5. Wait for Dev checks to pass; use `cloud_build` / golden artifacts when
   needed. Keep the branch current with `git rebase origin/main` if required.
6. Squash-merge and delete the branch, then sync:
   ```shell
   gh pr merge -R kismetpro/Voidline --squash --delete-branch
   git switch main && git pull --ff-only
   ```

Keep internal identifiers, package IDs, data directories, and service names
stable unless a change explicitly includes their migration and tests; user-facing
branding changes do not require renaming internal `voidline` code symbols.
