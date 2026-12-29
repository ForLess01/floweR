#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

./build-docs.sh --release

rm -rf .tmp-published-site
mkdir .tmp-published-site && cd .tmp-published-site

git init
git fetch .. generated-html
git fetch https://github.com/ForLess01/floweR.git generated-html
git checkout FETCH_HEAD
rm -rf -- ./*
cp -r ../.site/* .

git add --all
git commit -m 'EMPTY MESSAGE'
git push git@github.com:ForLess01/floweR.git HEAD:generated-html
