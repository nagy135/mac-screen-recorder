# Native macOS screen recording research

Researched 2026-10-27 against Apple documentation, WWDC24, and the installed Xcode SDK headers.

## Recommendation

Use **Swift + AppKit + ScreenCaptureKit**, targeting **macOS 15+**. Record straight to **H.264 MP4** with `SCRecordingOutput`. This is a supported native path; ffmpeg is unnecessary.

Apple's [WWDC24 ScreenCaptureKit session](https://developer.apple.com/videos/play/wwdc2024/10088/) introduces direct-to-file recording at 8:41 and walks through configuring the destination, file type, codec, and delegate callbacks. The installed `SCRecordingOutput.h` confirms availability starting in macOS 15.0, with H.264 and MPEG-4 as defaults.

## Recording and file readiness

1. Obtain the main display through `SCShareableContent` and construct a display `SCContentFilter`.
2. Configure an SDR `SCStream` with dimensions, cursor visibility, and a 30 fps maximum cadence.
3. Configure `SCRecordingOutputConfiguration` with the timestamped destination, `.mp4` file type, and `.h264` codec. Check reported format support at runtime.
4. Add the recording output **before** `startCapture()`, preserving the first sample.
5. On a stop request, call `stopCapture()` and wait for `recordingOutputDidFinishRecording`. Only that callback means the file is ready; then exit the app.

Apple explicitly describes the finish callback as the point at which recorded content is ready to use. MP4 still needs finalization, so “instant save” means a short container-finalization step rather than a second full encoding pass. A forced termination can damage an unfinished MP4.

The SDK also documents that changing an active stream's configuration stops its recording output. This first version fixes its display and configuration for the recording's lifetime.

Sources: [SCRecordingOutput](https://developer.apple.com/documentation/screencapturekit/screcordingoutput), [SCRecordingOutputConfiguration](https://developer.apple.com/documentation/screencapturekit/screcordingoutputconfiguration), [SCRecordingOutputDelegate](https://developer.apple.com/documentation/screencapturekit/screcordingoutputdelegate), and [Apple's recording demonstration and transcript](https://developer.apple.com/videos/play/wwdc2024/10088/).

## Minimal interface and global shortcut

AppKit's `NSStatusItem` provides a clickable menu bar item. `LSUIElement = true` makes the bundle an agent app with no Dock icon. A small non-template image preserves a red recording dot in either menu bar appearance; orange distinguishes startup and file finalization.

The recorder uses `RegisterEventHotKey` for **Command + Option + Shift + D**. Exclusive registration leaves an existing binding alone. If registration fails, the menu bar dot still works. The virtual key code follows the physical ANSI D key position, which may have a different label on non-QWERTY layouts. The destination panel takes keyboard focus and handles its own arrow keys. Neither operation needs an Accessibility event tap.

Sources: [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem), [LSUIElement](https://developer.apple.com/documentation/bundleresources/information-property-list/lsuielement), and the `RegisterEventHotKey` documentation in Apple's installed `CarbonEvents.h` SDK header.

## Permission and distribution constraints

macOS requires the user to authorize screen capture. The app checks with `CGPreflightScreenCaptureAccess`, requests with `CGRequestScreenCaptureAccess`, and explains how to grant access if capture is unavailable. It cannot promise immediate recording on the first launch or after permission is revoked. The operating system controls its additional capture indicators and reminders. Writing to Documents can separately trigger Files & Folders protection.

The app runs outside App Sandbox so it can use the requested fixed Documents destination. A sandboxed Mac App Store version would need a separate design for user-selected folder access and persistent security-scoped bookmarks.

Local development uses a persistent, app-specific certificate in a dedicated user Keychain, with a designated requirement that pins the bundle identifier and certificate. The installer keeps the path stable and checks signing compatibility before replacing an installed version. This allows macOS to recognize updates as the same code identity; the old ad-hoc approach was insufficient for reliable permission continuity. See [TN3127: Requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) and [Apple's code-signing guide](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html).

This is local development signing, not a public distribution identity. Reliable public binary distribution needs Developer ID signing and notarization; making the source repository public does not provide either. CI uses explicit ad-hoc signing, and its artifact is not accepted by the local installer.

Sources: [Apple's screen-recording privacy controls](https://support.apple.com/guide/mac-help/control-access-to-screen-and-system-audio-recording-mchld6aa7d23/mac), [CGPreflightScreenCaptureAccess](https://developer.apple.com/documentation/coregraphics/cgpreflightscreencaptureaccess()), [CGRequestScreenCaptureAccess](https://developer.apple.com/documentation/coregraphics/cgrequestscreencaptureaccess()), and [notarizing macOS software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Alternatives

- **macOS 12.3–14 support:** keep ScreenCaptureKit but send sample buffers to `AVAssetWriter` configured for `.mp4`. This also encodes during capture, but needs custom timestamp, backpressure, final-frame, and audio synchronization handling.
- **ffmpeg:** an optional fallback, with live H.264 encoding into MP4. It adds process lifecycle and dependency handling to an app that can already do this natively.
- **HEVC:** potentially smaller files, but H.264 is the conservative compatibility choice for sharing recordings.

Source for the older-native path: [AVAssetWriter](https://developer.apple.com/documentation/avfoundation/avassetwriter).
