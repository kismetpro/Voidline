# Voidline cloud-first development workflow

This repository is developed with a **small local footprint** and **GitHub
Actions for Rust and Flutter compilation**. Do not install full Rust or Flutter
toolchains or run full Cargo builds on a storage-constrained workstation.

本仓库采用“本地轻量修改 + 云端编译调试”的开发模式。不要在磁盘紧张的开发机上
安装完整 Rust/Flutter 工具链或执行全量 Cargo 编译。

## Local loop / 本地开发

Only lightweight checks run locally:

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

If an ignored `target/` or `apps/usque_gui/build/` directory is ever created,
remove it with `cargo clean` / `rm -rf apps/usque_gui/build` before it fills the
disk. Never commit build outputs, SDKs, `.toolchains/`, or `local.properties`.

## Cloud checks and debug builds / 云端检查与调试构建

Open a pull request to `main` and the lightweight **Dev** workflow runs:

- policy checks, Ruff, fast tooling unit tests, and `actionlint`
- Rust formatting, Clippy, and workspace tests on Ubuntu
- Flutter formatting, analysis, widget tests, Linux golden comparison, and a
  Linux debug preview compile
- Windows golden comparison

Manual cloud debugging:

```shell
# Compile the Rust debug workspace and Linux debug preview on GitHub Actions
gh workflow run dev.yml --ref <branch> -f cloud_build=true

# Format and statically analyze the Flutter lib and tests
gh workflow run dev.yml --ref <branch> -f analyze_dart=true

# Run Flutter widget and unit tests without the golden comparisons
gh workflow run dev.yml --ref <branch> -f test_dart=true

# Resolve Flutter packages and upload the updated pubspec.lock
gh workflow run dev.yml --ref <branch> -f update_pub_lock=true

# Regenerate the Android Gradle lockfile/verification metadata and run Android checks
gh workflow run dev.yml --ref <branch> -f update_android_lock=true

# Format Dart in the cloud and download the patch
gh workflow run dev.yml --ref <branch> -f format_dart=true
# Generate candidate golden images, then download and review the artifacts
gh workflow run dev.yml --ref <branch> -f update_goldens=true
gh run list --workflow=dev.yml --limit 1
gh run download <run-id> -n goldens-linux -D /tmp/voidline-goldens/linux
gh run download <run-id> -n goldens-windows -D /tmp/voidline-goldens/windows

# Watch or inspect a run
gh run watch <run-id>
gh run view <run-id> --log-failed
```

Golden artifacts are never committed by CI. Review every changed image and copy
only the intended files into `apps/usque_gui/test/goldens/` before committing.

After merge, the full **CI** workflow runs on `main` (and on `dev` /
`release/**` pushes). The compile-only **Build** workflow is manual dispatch
only: `gh workflow run build.yml --ref main` (or with its optional inputs).
Full CI remains the final cross-platform gate.

## Git workflow / Git 工作流

1. Sync `main`: `git switch main && git pull --ff-only`.
2. Create a topic branch: `git switch -c feat/<topic>` (or `fix/`, `chore/`,
   `docs/`, `ci/`).
3. Edit locally and run `python3 tool/dev_local.py`.
4. Commit with a Conventional Commit message, push, and open a PR:
   ```shell
   git add <files>
   git commit -m "feat(ui): ..."
   git push -u origin HEAD
   gh pr create --fill
   ```
5. Wait for Dev checks to pass; use `cloud_build` / golden artifacts when
   needed. Keep the branch current with `git rebase origin/main` if required.
6. Squash-merge and delete the branch, then sync:
   ```shell
   gh pr merge --squash --delete-branch
   git switch main && git pull --ff-only
   ```

Keep internal identifiers, package IDs, data directories, and service names
stable unless a change explicitly includes their migration and tests; user-facing
branding changes do not require renaming internal `usque` code symbols.
