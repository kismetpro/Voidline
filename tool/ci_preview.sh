#!/usr/bin/env bash
set -euo pipefail

output="$RUNNER_TEMP/preview"
mkdir -p "$output"
export LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11
apps/voidline_gui/build/linux/x64/debug/bundle/voidline_ui_preview > "$output/preview.log" 2>&1 &
process=$!
trap 'kill "$process" 2>/dev/null || true; wait "$process" || true' EXIT
for ((attempt = 0; attempt < 60; attempt++)); do
  if ! kill -0 "$process" 2>/dev/null; then
    cat "$output/preview.log"
    exit 1
  fi
  window=$(xdotool search --onlyvisible --all --pid "$process" --name 'Voidline' 2>/dev/null | head -1 || true)
  if [[ -n "$window" ]]; then
    sleep 3
    kill -0 "$process"
    import -window "$window" "$output/preview.png"
    test -s "$output/preview.png"
    exit 0
  fi
  sleep 1
done
cat "$output/preview.log"
exit 1
