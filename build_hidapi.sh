#!/bin/bash
# Builds the static hidapi library for Apple Silicon (build/) and Intel (build_x86/).
set -e
cd "$(dirname "$0")/lib/hidapi/"

MIN_MACOS=13.0

mkdir -p build
cd build
cmake .. -DBUILD_SHARED_LIBS=false -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS
make

cd ..
mkdir -p build_x86
cd build_x86
cmake .. -DBUILD_SHARED_LIBS=false -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS
make
