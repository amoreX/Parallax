#!/bin/bash
set -eu
cd "$(dirname "$0")"
contents="Parallax.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" .build/AppIcon.iconset
./prepare-model.sh
swiftc -O -whole-module-optimization -target arm64-apple-macos14.0 Sources/*.swift -o .build/Parallax
cp .build/Parallax "$contents/MacOS/"
cp Info.plist "$contents/"
cp LICENSE "$contents/Resources/"
cp -R Assets/* "$contents/Resources/"
swift Icon.swift
iconutil -c icns .build/AppIcon.iconset -o "$contents/Resources/AppIcon.icns"
codesign --force --sign - Parallax.app
codesign --verify --strict Parallax.app
