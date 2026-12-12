<p align="center"><img src="Assets/CableLoop.png" width="112" height="112" alt="A mint USB cable framing a mountain and coral sun"></p>

<h1 align="center">OpenFrameSync</h1>
<p align="center">Send photos from your Mac to a digital frame over USB, and bring favorites back.</p>
<p align="center"><strong>Version 1.0.0</strong> · <strong>macOS 14+</strong> · Works offline · MIT licensed</p>

OpenFrameSync is a free, community-built Mac app for managing photos on digital frames. Connect a frame, drop in a few JPEGs, and send them together. Photos travel directly over the cable. The app runs under your regular Mac account.

**Tested frame** · Lexar Pexar PX-110. JPEG uploads, browsing, and copying a file back have been verified on hardware. Bulk copy and deletion still need on-frame confirmation. If you own another model, a [compatibility report](CONTRIBUTING.md#report-a-frame) helps us decide which frames to support next.

## Download for Mac

[**Download OpenFrameSync.dmg**](https://github.com/anuditverma/OpenFrameSync/releases/latest/download/OpenFrameSync.dmg) · [Release notes and checksums](https://github.com/anuditverma/OpenFrameSync/releases)

Requires Apple silicon and macOS 14 or later. Open the disk image, drag **OpenFrameSync** to **Applications**, then eject the disk image. The app is ad hoc signed and lacks Apple notarization, so macOS may block it on first launch.

## Build and open the app

On macOS 14 or later, use Xcode or Apple Command Line Tools with **Swift 6 or later**. Check your toolchain with `swift --version`. To install the Command Line Tools, run `xcode-select --install`.

```sh
git clone https://github.com/anuditverma/OpenFrameSync.git
cd OpenFrameSync
./Scripts/build-app.sh
open .build/OpenFrameSync.app
```

The script creates a locally signed development app with its USB helper inside. Open the app bundle to use both components.

## Send your first photos

1. Connect the Pexar to your Mac with a USB data cable. On the frame, turn on **Settings → Manage photos → Transfer from computer**.
2. In OpenFrameSync, click **Check Connection**. To try the connection with a generated image, click **Send Test Photo**.
3. Drag JPEGs into the window or click **Choose Photos…**. Each drop or selection adds to the queue.
4. Click **Send Queue**. Choose **Stop After Current** to finish the current photo and leave the rest queued.

| Task | What to expect |
| --- | --- |
| Send photos | JPEGs up to 32 MiB each. The app preserves the image bytes and gives each upload a unique filename. Sending the same photo in a later session can create a second copy. |
| Browse the frame | **Browse Frame…** lists up to 100 entries directly inside the USB-visible DCIM folder. The frame’s slideshow library can differ from this list. |
| Copy photos back | Command-click individual files, Shift-click a range, or choose **Select All Files**. **Copy to Mac…** saves files up to 128 MiB each and keeps existing Mac files. |
| Delete from the frame | **Delete from Frame…** asks for confirmation and rechecks each selected file. A batch stops at the first error. The effect on the slideshow library depends on the frame. |

**If a transfer stops**, check the cable and the frame’s transfer setting, then click **Check Connection**. Photos still marked **Ready** can resume with **Send Queue**. For an unconfirmed upload, check the frame before adding the photo again. The queue lasts for the current app session.

## Contribute

Hardware reports, usability feedback, and focused pull requests are welcome. The [contributor guide](CONTRIBUTING.md) covers device reports, the SwiftUI app and native USB helper, and running the tests without a frame.

Released under the [MIT License](LICENSE).
