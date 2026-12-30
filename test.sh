#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
./prepare-model.sh
swiftc -O -whole-module-optimization -target arm64-apple-macos14.0 Tests/main.swift Sources/{Picture,Renderer,Studio,Session,Tracking,Bar,Screen,Wallpaper}.swift -o .build/check
cp -R Assets/* .build/
.build/check "$@"
