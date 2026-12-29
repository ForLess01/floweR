#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

rebuild=1
while test $# -gt 0; do
    case $1 in
        --dont-rebuild) rebuild=0; shift ;;
        *) echo "Unknown option $1"; exit 1 ;;
    esac
done

if test $rebuild == 1; then
    ./build-release.sh
fi

PATH="$PATH:$(brew --prefix)/bin"
export PATH

brew list flower-dev-user/flower-dev-tap/flower-dev > /dev/null 2>&1 && brew uninstall flower-dev-user/flower-dev-tap/flower-dev # Compatibility. Drop after a while
brew list forless01/local-tap/flower-dev > /dev/null 2>&1 && brew uninstall forless01/local-tap/flower-dev
brew list flower > /dev/null 2>&1 && brew uninstall flower

# Homebrew installs casks only from taps, so put the generated cask into a local one
local_tap="$(brew --repository forless01/local-tap)"
mkdir -p "$local_tap/Casks"
cp ./.release/flower-dev.rb "$local_tap/Casks/flower-dev.rb"

# Override HOMEBREW_CACHE. Otherwise, homebrew refuses to "redownload" the snapshot file
# Maybe there is a better way, I don't know
rm -rf /tmp/flower-from-sources-brew-cache
HOMEBREW_CACHE=/tmp/flower-from-sources-brew-cache brew install --cask forless01/local-tap/flower-dev

rm -rf "$(brew --prefix)/Library/Taps/flower-dev-user" # Compatibility. Drop after a while
