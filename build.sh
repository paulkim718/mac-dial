#!/bin/bash
# One-step build: fetches hidapi, builds it, builds MacDial.app into ./build/
# Usage: ./build.sh
set -e
cd "$(dirname "$0")"

command -v cmake >/dev/null || { echo "cmake is required: brew install cmake"; exit 1; }

git submodule update --init --recursive
./build_hidapi.sh

xcodebuild -project MacDial.xcodeproj -target MacDial -configuration Release \
  SYMROOT="$(pwd)/build/xcode" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  build

rm -rf build/MacDial.app
cp -R build/xcode/Release/MacDial.app build/
echo
echo "Built: $(pwd)/build/MacDial.app"
