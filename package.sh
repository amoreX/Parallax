#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v dmgbuild >/dev/null; then
  echo "Packaging requires dmgbuild. See README.md for setup." >&2
  exit 1
fi

./build.sh
swift Packaging/Background.swift
version=$(plutil -extract CFBundleShortVersionString raw Parallax.app/Contents/Info.plist)
out=".build/dist/$version"
name="Parallax-$version-arm64.dmg"
mkdir -p "$out"
work=$(mktemp -d .build/disk.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
dmgbuild -s Packaging/settings.py Parallax "$work/$name"
codesign --sign - --identifier local.nihal.Parallax.disk "$work/$name"
codesign --verify --strict "$work/$name"
hdiutil verify "$work/$name"
(
  mount="$PWD/$work/mounted"
  mkdir "$mount"
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$work/$name"
  trap 'hdiutil detach "$mount"' EXIT
  codesign --verify --deep --strict "$mount/Parallax.app"
  diff -r Parallax.app "$mount/Parallax.app"
  test "$(readlink "$mount/Applications")" = /Applications
)
mv "$work/$name" "$out/"
(cd "$out" && shasum -a 256 "$name" > SHA256SUMS.txt)
echo "Installer and checksum in $out"
