# Voidline developer skills

The plugin provides four skills for contributors to `kismetpro/Voidline`.
Open the application checkout when using a skill. Repository paths in the instructions refer to that checkout.

## Install

Register the marketplace from the `main` branch, then install `voidline-app@voidline-app`.

### Codex

```shell
codex plugin marketplace add kismetpro/Voidline --ref main
codex plugin add voidline-app@voidline-app
```

### Claude Code

```shell
claude plugin marketplace add 'kismetpro/Voidline#main'
claude plugin install voidline-app@voidline-app
```

To test a pull request before it reaches `dev`, open its checkout in a fresh CLI configuration.
Run `codex plugin marketplace add ./` or `claude plugin marketplace add ./` from the repository
root, then use the corresponding install command above.

## Skills

- [voidline-app-dev-loop](skills/voidline-app-dev-loop/SKILL.md) runs Linux/WSL checks and previews the UI with the fake engine.
- [voidline-app-quality-gates](skills/voidline-app-quality-gates/SKILL.md) selects the checks required for a particular diff.
- [voidline-app-privileged-safety](skills/voidline-app-privileged-safety/SKILL.md) identifies workstation-safe checks and the environments needed for live operations.
- [voidline-app-platform-packaging](skills/voidline-app-platform-packaging/SKILL.md) locates the platform build and package verification procedures.
