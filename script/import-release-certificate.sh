#!/usr/bin/env bash
# Imports the release certificate into a temporary keychain. Only for GitHub Actions, where the machine is thrown away
set -euo pipefail

: "${CERTIFICATE_P12_BASE64:?}" "${CERTIFICATE_PASSWORD:?}" "${RUNNER_TEMP:?}"
keychain="$RUNNER_TEMP/release.keychain-db"
p12="$RUNNER_TEMP/release.p12"
keychain_password="$(uuidgen)"
trap 'rm -f "$p12"' EXIT

(umask 077; base64 --decode <<< "$CERTIFICATE_P12_BASE64" > "$p12")
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings "$keychain" # Never lock it by timeout
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$p12" -k "$keychain" -P "$CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" > /dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security find-identity -p codesigning "$keychain"
