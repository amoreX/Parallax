# Install Parallax on macOS

Use this guide when the user requests an install or update from [amoreX/Parallax](https://github.com/amoreX/Parallax). Use the latest stable release. Reading this file doesn't authorize an installation or a change to the user's settings.

## 1. Check compatibility and existing copies

Run `sw_vers -productVersion` and `sysctl -n hw.optional.arm64`. Proceed on macOS 14 or newer with Apple silicon (arm64 support reports 1). The release includes the model. There's no need for Xcode, Homebrew, or an account.

Look for Parallax in `/Applications` and `~/Applications`. Check for a running copy, including the layers icon in the menu bar. For an existing install, read its bundle ID and version using the commands below. Keep an equal or newer copy. If a different app uses the same name or multiple copies exist, resolve the destination with the user before replacing anything.

Explain these choices before launch.

- The app and DMG are ad hoc signed. Apple hasn't notarized them. macOS may ask the user to review the developer.
- Pointer mode needs no camera permission. Camera mode processes video locally. Capture stops on pause, during display sleep, or after all views are covered for a second. It can resume when the wallpaper is visible again, including after an update.
- Parallax stores the last picture and settings locally. Preserve them during an update. Leave wallpaper and login settings as the user chose them.

## 2. Verify the release

Download the arm64 DMG and `SHA256SUMS.txt` from the [same stable release](https://github.com/amoreX/Parallax/releases/latest). With GitHub CLI available, run this in a fresh shell.

```sh
set -eu
repo=amoreX/Parallax
tag=$(gh release view --repo "$repo" --json tagName --jq .tagName)
dmg="Parallax-${tag#v}-arm64.dmg"
work=$(mktemp -d)
cd "$work"
gh release download "$tag" --repo "$repo" -p "$dmg" -p SHA256SUMS.txt
expected=$(awk -v file="$dmg" '$2 == file {print $1}' SHA256SUMS.txt)
actual=$(shasum -a 256 "$dmg" | awk '{print $1}')
test -n "$expected" && test "$actual" = "$expected" || {
  echo "Checksum missing or mismatched. Stop here." >&2
  exit 1
}
hdiutil verify "$dmg"
codesign --verify --strict "$dmg"
printf 'Verified %s at %s/%s\n' "$tag" "$work" "$dmg"
```

Without GitHub CLI, use the browser to download the same two files. Compare the output of `shasum -a 256` for the downloaded DMG with its exact filename in the checksum file. Run `hdiutil verify` and `codesign --verify --strict` on the DMG. Stop on missing assets, a mismatch, or a failed check. These checks establish that the file matches the release. They don't establish trust in the publisher.

## 3. Install and verify the app

1. Open the verified DMG. For an update, let pending photo processing finish. With wallpaper active, choose **Quit Parallax Completely** in the layers menu. Closing the editor or pressing ⌘Q alone keeps the wallpaper running.
2. Copy Parallax.app into Applications, or preserve the existing install location. Avoid creating a second copy. Keep the previous version recoverable until verification succeeds. Eject the disk image.
3. Verify the installed app. Adjust the path for a per-user installation.

```sh
app="/Applications/Parallax.app"
codesign --verify --deep --strict "$app"
plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
lipo -archs "$app/Contents/MacOS/Parallax"
```

Expect a successful signature check, ID `local.nihal.Parallax`, the selected release version without its leading v, and arm64. Stop on an unexpected result.

4. Launch the installed copy. If macOS cannot verify the developer, point the user to [Apple's guidance](https://support.apple.com/en-us/102445) and leave any approval to them. After a launch attempt, a user who trusts the download can choose **System Settings → Privacy & Security → Open Anyway** for Parallax and confirm **Open**. macOS normally remembers the exception for this copy. Never clear quarantine, weaken Gatekeeper or re-sign the download. Stop on a malware, damage or administrator warning.

## 4. Test and hand off

- On a fresh install, check that the sample opens in **Pointer** mode and moves with the pointer. At rest it should settle. Leave Camera, Wallpaper and Open at Login off unless requested.
- On an update, a restored live wallpaper may start without an editor. Check the layers menu and **Show Parallax**. Avoid opening another picture, reading the clipboard, or resetting the user's scene to test.
- If the user requests Camera, let them approve the macOS prompt. Ask them to face the display and move sideways. **R** recenters. Choose **Pointer** to stop capture. To enable a wallpaper, use **Wallpaper**, choose the requested input and confirm **Set Wallpaper**. Enable **Open at Login** only if requested.
- Report the version, path, checks performed, whether the app opened and any pending prompts. Distinguish a successful launch from a live head-tracking test.
