#!/usr/bin/env bash
# Sourced only by the signed APK build step, after dependency resolution.
set -euo pipefail
umask 077
: "${VOIDLINE_ANDROID_KEYSTORE_BASE64:?missing Android keystore}"
: "${VOIDLINE_ANDROID_STORE_PASSWORD:?missing Android store password}"
: "${VOIDLINE_ANDROID_KEY_ALIAS:?missing Android key alias}"
: "${VOIDLINE_ANDROID_KEY_PASSWORD:?missing Android key password}"
VOIDLINE_ANDROID_KEYSTORE=$(mktemp "$RUNNER_TEMP/voidline-release.XXXXXXXX")
export VOIDLINE_ANDROID_KEYSTORE
trap 'rm -f -- "$VOIDLINE_ANDROID_KEYSTORE"' EXIT
printf '%s' "$VOIDLINE_ANDROID_KEYSTORE_BASE64" | base64 --decode > "$VOIDLINE_ANDROID_KEYSTORE"
unset VOIDLINE_ANDROID_KEYSTORE_BASE64
test -s "$VOIDLINE_ANDROID_KEYSTORE"
