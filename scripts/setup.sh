#!/usr/bin/env sh

set -e

pushd vendors/dialog
sh build.sh
popd

pushd vendors
wget https://github.com/nicbarker/clay/releases/download/v0.14/clay-odin.zip
unzip clay-odin.zip
rm -rf ./__MACOSX # Yeah...
popd