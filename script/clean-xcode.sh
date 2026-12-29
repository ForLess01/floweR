#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

./script/check-uncommitted-files.sh

rm -rf ~/Library/Developer/Xcode/DerivedData/floweR-*
rm -rf ./xcode/.xcode-build

rm -rf ./xcode/floweR.xcodeproj
./generate.sh
