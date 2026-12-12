# OpenFrameSync
A free, open-source, native macOS application for transferring photos to compatible digital photo frames directly over USB. The Pexar prototype uses macOS Image Capture for USB transfers. No cloud. No subscriptions. Just your memories.

## Development prototype

The prototype sends a queue of JPEGs to a Lexar Pexar frame over USB without
administrator privileges. Additional frame models require separate hardware
verification.

1. On a Mac with the Swift command-line tools installed, run
   `./Scripts/build-app.sh`. This prototype does not require Homebrew or gPhoto2.
2. Open `.build/OpenFrameSync.app` in Finder, or run
   `open .build/OpenFrameSync.app`. This is a local development build.
3. Connect the frame with a USB data cable and enable **Settings → Manage photos
   → Transfer from computer** on the frame.
4. Use **Choose Photos…** or drop JPEGs from Finder to add to the queue. Later
   selections and drops append to the list. Use the X beside an item to remove it.
5. Click **Send Queue** once the frame is ready. Photos transfer in order. Use
   **Stop After Current** to leave the remaining photos queued.
6. Check the frame to see the photos. **Send Test Photo** sends a generated
   blue JPEG with a unique label.

OpenFrameSync accepts JPEGs up to 32 MiB each. It preserves the original image
bytes, leaves the Mac files untouched, and uses unique filenames on the frame.
The queue stays in the window for the current session. If the frame
is unavailable before the next photo starts, the photo stays marked Ready.
Reconnect and click **Check Connection** to continue. If a transfer stops
with an unconfirmed outcome, check the frame before removing and re-adding
that photo. Sending the queue again sends only items still marked Ready.

Use **Browse Frame…** to see the first 100 entries exposed in the frame’s
DCIM folder over USB. Command-click to add individual files to the selection,
Shift-click to select a range, or use **Select All Files** to select the files
shown. **Copy to Mac…** saves the selection to a folder without replacing
existing files. **Delete from Frame…** confirms the selected files, rechecks
each file on the connected frame, and refreshes the listing afterward.
Each batch stops on the first error and reports how many files succeeded. The browser only manages the USB-visible folder. Whether a
deleted USB file is also removed from the slideshow depends on the frame.
Copies from the frame are limited to 128 MiB per file in this prototype.

Run `swift test` to check target selection and transfer results without a frame,
and `.build/OpenFrameSync.app/Contents/MacOS/PexarPTP --self-test` to check JPEG
generation and PTP metadata.

If the standalone Apple Command Line Tools can't load the Swift Testing macros,
pass their installed location explicitly:

```sh
testing_plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
swift test --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$testing_plugin"
```
