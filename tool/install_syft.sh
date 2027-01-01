#!/usr/bin/env bash
# Linux x64 only. Extract the pinned binary into this job's temporary directory.
set -euo pipefail

version=1.58.0
sha256=8bf6b1b9f1cd0b9eaca595f8f4b45f5d2815850a5b0f78d31fac0023772d24e8
directory=$(mktemp -d "$RUNNER_TEMP/syft.XXXXXXXX")
cd "$directory"
curl --fail --silent --show-error --location --retry 3 --proto '=https' \
  "https://github.com/anchore/syft/releases/download/v${version}/syft_${version}_linux_amd64.tar.gz" \
  --output syft.tar.gz
echo "$sha256  syft.tar.gz" | sha256sum --check
tar -xzf syft.tar.gz syft
echo "cmd=$directory/syft" >> "$GITHUB_OUTPUT"
