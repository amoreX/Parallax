# Parallax

Turn a still picture into a live Mac wallpaper. Move your head or pointer to look around the foreground and see the background shift behind it.

**[Website](https://amorex.github.io/Parallax/) · [Download the Apple silicon DMG](https://github.com/amoreX/Parallax/releases/download/v1.7.0/Parallax-1.7.0-arm64.dmg) · [Agent install guide](agentinstall.md) · [Build from source](#build-and-test)**

<img src="Docs/preview.webp" width="540" alt="The viewpoint moves around an armored figure in a bright corridor, with the foreground moving faster than the walls.">

*The sample scene with Prism enabled. This loop uses a scripted viewpoint to show the effect. In the app, you control the motion.*

## Install

Requires **macOS 14 or later** on an **Apple silicon** Mac. The release includes the depth model and works offline.

1. Open the [DMG](https://github.com/amoreX/Parallax/releases/download/v1.7.0/Parallax-1.7.0-arm64.dmg) and drag **Parallax** into **Applications**. If updating an active wallpaper, choose **Quit Parallax Completely** from the layers menu first.
2. Eject the disk image and launch Parallax from Applications.
3. If macOS can't verify the developer and you trust this download, go to **System Settings → Privacy & Security**, scroll to **Open Anyway** for Parallax, and confirm **Open**. macOS remembers this choice for that copy. An update may need another approval.

The DMG and app are locally signed. Apple hasn't notarized them. Check the [release checksum](https://github.com/amoreX/Parallax/releases/latest) and [Apple’s first-launch guidance](https://support.apple.com/en-us/102445). If macOS reports damage or malware, stop. Camera permission is optional and separate.

**With an agent** — Give a Mac agent this prompt.

> Install Parallax from https://github.com/amoreX/Parallax using agentinstall.md. Verify the release and test the sample in Pointer mode. Explain any macOS prompts and leave camera access, wallpaper and login settings to me.

## Try it

1. Move the pointer across the sample. Drag in a photo, open one with **⌘O**, or paste with **⌘V**. The first photo may take a few seconds to process.
2. Adjust **Depth** to set the range of motion. Open the sliders for **Fit**, **Fill**, or **Prism**. A distinct subject against a distant background works especially well.
3. For head tracking, choose **Camera** and face the screen as macOS grants access. Move sideways or lean closer. Press **R** to center your current position. Use **Flip X** to reverse horizontal movement.
4. Choose **Wallpaper** → **Pointer** or **Camera** → **Set Wallpaper**. To resume after restarting your Mac, enable **Open at Login** in the sliders menu.

### When several people are in view

Parallax starts with the largest visible face, then follows its position, motion and size. Someone stepping closer won't automatically take over. If the viewer disappears, the view holds for up to 1.2 seconds. After that, Parallax can pick a new viewer and center the scene on them.

Tracking uses rectangles from Apple Vision. People who overlap can still confuse it. To start fresh, choose **Pointer**, then **Camera** with the intended viewer closest. **R** recenters the current viewer.

### Desktop and displays

The wallpaper runs behind Finder icons. While it's active, closing the editor or pressing **⌘Q** leaves Parallax in the menu bar. Use the layers icon to reopen the editor, switch inputs, or choose one of these actions.

- **Stop Live Wallpaper** restores the desktop and keeps the effect off next launch.
- **Quit Parallax Completely** exits the app. Your saved wallpaper returns next launch.

For two displays, use extended mode in macOS, arrange them in Displays settings, choose **Fill**, then press **⌘D** before setting the wallpaper. Parallax assumes centered displays with no gap. Alignment depends on the physical dimensions the displays report.

| Shortcut | Action |
| --- | --- |
| ⌘O / ⌘V | Open or paste a picture |
| Space | Pause or resume the view |
| R | Recenter the camera |
| F / Esc | Toggle full screen / leave full screen |
| ⌘D | Span displays |
| ⌘L | Set or edit the live wallpaper |

## Privacy

- Pointer mode works without camera access. Camera frames are processed on this Mac. Parallax doesn't record or upload video, save face data, or identify people.
- **Pause Motion** freezes the view and stops the camera. Camera mode also stops capture when the displays sleep or when every Parallax view has been fully covered for a second. Tracking resumes when a view is visible and motion is enabled. Choose **Pointer** to leave the camera off.
- Parallax keeps a local copy of the last picture and its settings in `~/Library/Application Support/Parallax/`. Switching pictures replaces that copy. The original stays unchanged.

## How it works

ImageIO decodes the first frame of a picture up to 6144 pixels on its longest edge. [Depth Anything V2 Small](https://github.com/DepthAnything/Depth-Anything-V2) estimates relative depth once per picture using Core ML. Metal projects a mesh from the moving viewpoint and samples nearby colors at similar depths to fill exposed areas. A single picture contains no view behind its subjects, so large movements can stretch complex edges. Lower Depth if you notice this.

The camera filter ignores small tremors, checks unusually large jumps against a second observation, and responds to ordinary movement on the first frame. When the scene is still, a lightweight brightness check lets Parallax run face detection less often. Detected movement brings it back to full speed.

The wallpaper targets 60 fps during motion. Once the view settles, Parallax stops the render loop. Pointer mode checks for cursor movement with one timer shared across displays. The app releases the depth model after processing the photo and releases the editor view when you close it.

## Build and test

Use an Apple silicon Mac with macOS 14 or later and the Xcode Command Line Tools. The first build downloads [Apple's Core ML model](https://developer.apple.com/machine-learning/models/), verifies its pinned SHA-256 checksum, and compiles it locally.

```sh
git clone https://github.com/amoreX/Parallax.git
cd Parallax
./build.sh
open Parallax.app
```

Run the tests from the project root. Use a logged-in desktop for the window tests. They use temporary session stores and simulated camera detections.

```sh
./test.sh               # Metal, image decoding, motion timing, face selection and saved settings
./test.sh --wallpaper   # Live desktop windows, tracking handoff and teardown
./test.sh --restore     # Relaunch from an isolated saved session
./test.sh --preview     # Optional, writes Preview.mp4 using ffmpeg
```

### Package a DMG

The optional packaging script requires Python 3 and dmgbuild. It verifies the disk image, mounts it read-only, checks the app signature and compares the packaged app to the build. The DMG and checksum go into `.build/dist/<version>/`.

```sh
python3 -m venv .build/packaging
source .build/packaging/bin/activate
python -m pip install dmgbuild==2.0.0
./package.sh
```

## License

Parallax is available under the [MIT License](LICENSE). The bundled Depth Anything V2 Small model has a separate [Apache 2.0 license](Assets/Apache-2.0.txt) and [notice](Assets/NOTICE.txt).
