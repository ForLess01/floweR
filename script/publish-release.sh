#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

build_version=""
cask_git_repo_path=""
while test $# -gt 0; do
    case $1 in
        --build-version) build_version="$2"; shift 2;;
        --cask-git-repo-path) cask_git_repo_path="$2"; shift 2;;
        *) echo "Unknown option $1"; exit 1;;
    esac
done

if test -z "$build_version"; then
    echo "--build-version flag is mandatory" > /dev/stderr
    exit 1
fi

if ! test -d "$cask_git_repo_path"; then
    echo "--cask-git-repo-path is a mandatory flag that must point to existing directory" > /dev/stderr
    exit 1
fi

./test.sh
./build-release.sh --build-version "$build_version"

git tag -a "v$build_version" -m "v$build_version" && git push git@github.com:rendo/floweR.git "v$build_version"
link="https://github.com/rendo/floweR/releases/new?tag=v$build_version"
open "$link" || { echo "$link"; exit 1; }
sleep 1
open -R "./.release/floweR-v$build_version.zip"

echo "Please upload .zip to GitHub release and hit Enter"
read -r

./script/build-brew-cask.sh \
    --cask-name flower \
    --zip-uri "https://github.com/rendo/floweR/releases/download/v$build_version/floweR-v$build_version.zip" \
    --build-version "$build_version"

eval "$cask_git_repo_path/pin.sh"
cp -r .release/flower.rb "$cask_git_repo_path/Casks/flower.rb"

./script/publish-site.sh
