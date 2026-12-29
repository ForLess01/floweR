#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

export SWIFTPM_WARNINGS_AS_ERRORS=1
./build-debug.sh
./swift-test.sh

./.debug/flower -h > /dev/null
./.debug/flower --help > /dev/null
./.debug/flower -v | grep -q "0.0.0-SNAPSHOT SNAPSHOT"
./.debug/flower --version | grep -q "0.0.0-SNAPSHOT SNAPSHOT"

./lint.sh
./generate.sh
./script/check-uncommitted-files.sh

echo
echo "✅ All tests have passed successfully"
