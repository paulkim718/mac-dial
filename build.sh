#!/bin/bash
# Builds MacDial.app into ./build/ (no cmake or submodule needed; hidapi is compiled into the app).
# You can also just open MacDial.xcodeproj in Xcode and press Cmd+B.
set -e
cd "$(dirname "$0")"

xcodebuild -project MacDial.xcodeproj -target MacDial -configuration Release \
  SYMROOT="$(pwd)/build/xcode" \
  build

rm -rf build/MacDial.app
cp -R build/xcode/Release/MacDial.app build/
echo
echo "Built: $(pwd)/build/MacDial.app"
