#!/usr/bin/env bash
# Linux development entry point. Local SDK paths remain outside Git.
set -euo pipefail
voidline_dev_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != Linux ]]; then
    printf '%s\n' 'This entry point requires Linux or WSL.' >&2
    exit 1
fi
if [[ -f "$voidline_dev_root/.toolchains/env.sh" ]]; then
    # shellcheck source=/dev/null
    source "$voidline_dev_root/.toolchains/env.sh"
fi
# Keep Windows PATH imports out of this process without changing WSL settings.
IFS=: read -r -a voidline_dev_paths <<< "$PATH"
voidline_dev_linux_paths=()
for voidline_dev_path in "${voidline_dev_paths[@]}"; do
    case "$voidline_dev_path" in
        /mnt/[a-z]/*|'') ;;
        *) voidline_dev_linux_paths+=("$voidline_dev_path") ;;
    esac
done
PATH="$(IFS=:; printf '%s' "${voidline_dev_linux_paths[*]}")"
export PATH
voidline_dev_python="$(command -v python3 || command -v python)"
case "$voidline_dev_python" in
    /mnt/[a-z]/*|*.exe|*.bat|*.cmd)
        printf '%s\n' 'Use a Linux Python executable.' >&2
        exit 1
        ;;
esac
exec "$voidline_dev_python" "$voidline_dev_root/tool/linux_dev.py" "$@"
