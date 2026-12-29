#!/usr/bin/env bash
# Keep the signing identity within one packaging step on the hosted runner.
set -euo pipefail
package_umask=$(umask)
umask 077
export -n LINUX_SIGNING_KEY_BASE64
key=$(mktemp "$RUNNER_TEMP/voidline-signing.XXXXXXXX")
trap 'rm -f -- "$key"' EXIT
extra=()
case "$1" in
  true)
    printf '%s' "${LINUX_SIGNING_KEY_BASE64:?missing Linux signing key}" | base64 --decode > "$key"
    unset LINUX_SIGNING_KEY_BASE64
    test -s "$key"
    ;;
  false)
    openssl genpkey -algorithm ED25519 -out "$key"
    extra+=(--test-signing)
    ;;
  *) exit 2 ;;
esac
# Keep the key private while letting archive tools preserve normal payload modes.
umask "$package_umask"
version="$(python3 -c 'import re,pathlib; print(re.search(r"(?ms)^\[workspace\.package\].*?^version = \"([^\"]+)\"", pathlib.Path("Cargo.toml").read_text())[1])')"
python3 tool/linux_package.py \
  --bundle "apps/voidline_gui/build/linux/$2/release/bundle" \
  --rust "target/$3/release" \
  --output "$RUNNER_TEMP/linux-packages" \
  --architecture "$4" --version "$version" \
  --signing-key "$key" "${extra[@]}"
