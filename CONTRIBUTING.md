# Contributing to OpenFrameSync

## Report a frame

[Open an issue](https://github.com/anuditverma/OpenFrameSync/issues) with the brand and exact model, macOS version, OpenFrameSync version, and the transfer setting you used. Say which actions you tried and what you saw on both the Mac and the frame. A report that discovery failed is useful too.

Use a disposable photo for transfer tests. Omit USB serial numbers, personal file paths, and private photos from logs and screenshots. If you only tested discovery, report that result so readers can tell which operations still need testing.

## Work on the app

Follow the [build instructions](README.md#build-and-open-the-app). The project has two executable targets:

- `Sources/OpenFrameSync/` contains the SwiftUI window, transfer queue, frame browser, and the Swift code that invokes the bundled helper.
- `Sources/PexarPTP/` contains the Objective-C helper. It opens an Image Capture session and issues Picture Transfer Protocol (PTP) commands to the frame.

Run these checks from the repository root after building the app. Both work without a connected frame.

```sh
swift test
.build/OpenFrameSync.app/Contents/MacOS/PexarPTP --self-test
```

If the standalone Command Line Tools report a missing Swift Testing macro plugin, pass its installed path explicitly:

```sh
testing_plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
swift test --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$testing_plugin"
```

Keep a pull request focused on one change. Describe the user-visible behavior and list the checks you ran. For hardware changes, identify the model and operations exercised. For interface changes, include a screenshot with sample filenames.
