#!/usr/bin/env bash
# Run only in the Android directory of a disposable Dev maintenance checkout.
set -euo pipefail

mode=${1:?expected gradle or gradle-agp}
case "$mode" in
  gradle|gradle-agp) ;;
  *) echo "Unexpected Android upgrade mode: $mode" >&2; exit 2 ;;
esac

# https://gradle.org/release-checksums/#9.9.4
version=9.9.4
distribution=b2e9488498a2495d12f499d55c9a16fc48b1961ef051d384e13276e333de9f9b
wrapper=621008afc4f5d59357fcf06ffa644dd5aade5e091bdc363742710445f73cdaf8
url="https://services.gradle.org/distributions/gradle-$version-bin.zip"

test -f gradle/verification-metadata.xml
test -f app/gradle.lockfile
git diff --exit-code HEAD -- settings.gradle.kts gradlew gradlew.bat gradle/wrapper
scratch=$(mktemp -d "${RUNNER_TEMP:?}/android-wrapper.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

# Generate all wrapper files from the verified distribution in an empty project.
# This does not execute the old wrapper or resolve any Android dependencies.
curl --fail --silent --show-error --location --proto '=https' --retry 3 \
  "$url" -o "$scratch/distribution.zip"
echo "$distribution  $scratch/distribution.zip" | sha256sum --check
unzip -q "$scratch/distribution.zip" -d "$scratch"
mkdir "$scratch/project"
touch "$scratch/project/settings.gradle.kts"
"$scratch/gradle-$version/bin/gradle" -p "$scratch/project" --no-daemon wrapper \
  --gradle-version "$version" --distribution-type bin --gradle-distribution-sha256-sum "$distribution"
generated="$scratch/project/gradle/wrapper"
echo "$wrapper  $generated/gradle-wrapper.jar" | sha256sum --check
grep -Fx "distributionSha256Sum=$distribution" "$generated/gradle-wrapper.properties"
grep -Fx "distributionUrl=https\\://services.gradle.org/distributions/gradle-$version-bin.zip" \
  "$generated/gradle-wrapper.properties"

cp "$scratch/project/gradlew" "$scratch/project/gradlew.bat" .
cp "$generated/gradle-wrapper.jar" "$generated/gradle-wrapper.properties" gradle/wrapper/
if [[ "$mode" == gradle-agp ]]; then
  old='    id("com.android.application") version "9.1.1" apply false'
  new='    id("com.android.application") version "9.5.3" apply false'
  test "$(grep -Fxc "$old" settings.gradle.kts)" = 1
  sed -i '/id("com.android.application") version "9\.1\.1" apply false/s/"9\.1\.1"/"9.5.3"/' settings.gradle.kts
  grep -Fx "$new" settings.gradle.kts
fi
