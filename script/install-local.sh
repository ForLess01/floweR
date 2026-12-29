#!/bin/bash
# Builds floweR and the CLI, signs them with a certificate from your keychain and, with --install, replaces the installed copy.
# Signing every version with the same certificate is what makes macOS keep the Accessibility permission.
# Works with the bash 3.2 that macOS ships.
#
# Usage: script/install-local.sh <version> [--install]
# FLOWER_CODE_SIGN_IDENTITY picks a certificate. By default the first valid one in the keychain is used.
set -euo pipefail
cd "$(dirname "$0")/.."
source ./versions.sh

version="${1:?usage: script/install-local.sh <version> [--install]}"
do_install="${2:-}"
app_id="dev.rendo.flower"
app="/Applications/floweR.app"
cli="$HOME/.local/bin/flower"
backups="$HOME/Library/Application Support/floweR/Backups"
out="$PWD/.local-build"

identity="${FLOWER_CODE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/^ *1\)/ { print $2 }')}"
if [ -z "$identity" ]; then
    echo "No code signing certificate found. Create one: dev-docs/development.md, 'Create codesign certificate'" >&2
    exit 1
fi

rm -rf "$out"
mkdir -p "$out"
printf '%s\n%s\n%s\n' "$version" "$(git rev-parse HEAD)" "$(git rev-parse --short HEAD)" > "$out/build-info.txt"
export SWIFTPM_MACOS_MIN_DEPLOYMENT_TARGET="$MACOS_MIN_DEPLOYMENT_TARGET"

build_cli() {
    swift build -c release --arch arm64 --product flower \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __flower_build -Xlinker "$out/build-info.txt"
    cp "$(swift build -c release --arch arm64 --product flower --show-bin-path)/flower" "$out/flower"
}
build_app() {
    cd xcode
    /usr/bin/xcrun xcodebuild build -scheme floweR -destination "generic/platform=macOS" -configuration Release \
        -derivedDataPath .xcode-build MARKETING_VERSION="$version" FLOWER_CODE_SIGN_IDENTITY="-" \
        FLOWER_BUILD_INFO_LDFLAGS="-sectcreate __TEXT __flower_build $out/build-info.txt" \
        MACOSX_DEPLOYMENT_TARGET="${MACOS_MIN_DEPLOYMENT_TARGET}.0"
    ditto .xcode-build/Build/Products/Release/floweR.app "$out/floweR.app"
}
(set -e; build_cli) > "$out/cli.log" 2>&1 & cli_pid=$!
(set -e; build_app) > "$out/app.log" 2>&1 & app_pid=$!
failed=0
wait "$cli_pid" || { failed=1; tail -15 "$out/cli.log" >&2; }
wait "$app_pid" || { failed=1; grep -E "error:|FAILED" "$out/app.log" | tail -15 >&2; }
[ "$failed" = 0 ] || exit 1

codesign -f -s "$identity" --identifier "$app_id.cli" "$out/flower"
codesign -f -s "$identity" --entitlements resources/floweR.entitlements "$out/floweR.app"
codesign --verify --deep --strict "$out/floweR.app"

# macOS keeps the permission when the new app meets the requirement of the installed one
requirement="$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^\(# \)*designated => //p' || true)"
if [ -n "$requirement" ] && codesign --verify -R="$requirement" "$out/floweR.app" 2>/dev/null; then
    echo "Same signature as the installed app: macOS keeps the Accessibility permission"
else
    echo "The installed app has another signature: macOS will ask for the Accessibility permission once"
fi
echo "Built $out/floweR.app $version"
[ "$do_install" = "--install" ] || exit 0

running() { pgrep -f "$app/Contents/MacOS/" > /dev/null; }
if [ -d "$app" ]; then
    old_version="$(defaults read "$app/Contents/Info" CFBundleShortVersionString)"
    backup="$backups/$old_version.$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$backup"
    if [ -f "$cli" ]; then cp -p "$cli" "$backup/flower"; fi
    defaults export "$app_id" "$backup/preferences.plist"
    if running; then osascript -e "tell application id \"$app_id\" to quit" || true; fi
    for _ in $(seq 20); do running || break; sleep 0.5; done
    if running; then echo "floweR didn't quit. Nothing was replaced" >&2; exit 1; fi
    # In a zip, because macOS could open an unpacked copy instead of the installed one
    ditto -c -k --keepParent "$app" "$backup/floweR.zip"
    rm -rf "$app"
    echo "Previous version saved in $backup"
fi
ditto "$out/floweR.app" "$app"
mkdir -p "$(dirname "$cli")"
install -m 755 "$out/flower" "$cli"
open "$app"
echo "Installed floweR $version"
