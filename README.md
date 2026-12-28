# Mac Screen Recorder

A small native macOS menu bar app. Open it to start a floating **3, 2, 1** countdown, then record. Press **⌘⌥⇧D** or click the red dot to stop. Press **↑** to show the saved MP4 or MP3 in Finder, **↓** to trim it in [Video Editor](#install-video-editor-optional), or **Q** to move it to the Trash. Recordings go to `~/Documents` by default. Choose another folder under **Settings**. The recorder quits after you choose.

The app encodes recordings as you go. No separate encoder installation, recording window, or Dock icon is needed.

## Preview

Hover over the countdown to pause it and choose what to record. Move the pointer away to restart the full **3, 2, 1** countdown.

[![Over a Finder window, the pointer pauses the countdown at 1, turns on Mac audio, and moves away. The countdown restarts at 3 and finishes.](docs/media/preview.webp)](docs/media/preview.mp4)

[Watch or download the MP4](docs/media/preview.mp4) (8 seconds, 250 KB).

## Keyboard shortcuts

Use any launcher to open the app. For example, assign **⌘⌥⇧R** in Raycast. The recorder itself registers just **⌘⌥⇧D** (Command + Option + Shift + D for Done) during startup and recording. If that shortcut is taken, the countdown still runs. Click the menu bar dot to cancel or stop.

| Shortcut | When | Action |
| --- | --- | --- |
| **⌘⌥⇧D** | During the countdown | Cancel without saving. |
| **⌘⌥⇧D** | Recording video or audio only | Stop, save the MP4 or MP3 and focus the destination panel. |
| **↑** | Destination panel | Reveal the recording in Finder. |
| **↓** | Destination panel | Open the recording in [Video Editor](#install-video-editor-optional). |
| **Q** | Destination panel | Move the recording to the Trash and quit. |
| **Esc** | Destination panel | Keep the recording and close the panel without opening another app. |
| **Return** | Selecting an area | Apply the selection and return to the countdown. |
| **Esc** | Selecting an area | Clear the selection and return to the countdown with the whole display selected. |

## Use

Requires **macOS 15 or later**. Build with Xcode 16+ / Swift 6+ and its command line tools:

```sh
./scripts/install.sh
open "/Applications/Mac Screen Recorder.app"
```

The installer builds the camera-icon app, signs it with a persistent local certificate, and installs it into `/Applications`. It does not launch the app or start recording. Run the same script after pulling updates. Stop an active recording before installing.

On first launch, allow **Screen & System Audio Recording** in System Settings → Privacy & Security. macOS may require you to quit and reopen the app after granting access. Documents access may also need approval. Once capture is ready, a small centered widget shows 3, 2, 1 for one second each, then disappears before recording starts. It does not take keyboard focus. Click the menu bar dot or press **⌘⌥⇧D** during the countdown to cancel without creating a recording or opening another app.

Hover over the countdown to replace it with audio controls and pause it. The bottom of the panel shows how to stop or cancel. Click the red **Cancel** button at the top right to cancel without creating a recording. Enable **Mac audio** to include the Mac's sound, **Microphone** to include the default input device, or both. Both switches start off for each recording. Moving away restarts the full **3, 2, 1** countdown with your choices; hovering again lets you revise them. The controls stay paused while macOS asks for microphone permission. If access is denied, the microphone switch stays off and a warning icon opens its System Settings permission page. With video enabled, ScreenCaptureKit includes the selected audio in the MP4.

**Audio only** — Turn on either audio source to reveal **Disable video** below the microphone switch. Enable it to save an MP3. Choose **Microphone** alone for voice notes, **Mac audio** alone for system sound, or both for a single mix. Turning off the last source hides and resets **Disable video**. Each new recording starts with video enabled. Click the red dot or press **⌘⌥⇧D** to stop and open the destination panel.

With multiple displays, click the monitor button with up and down arrows beside **Cancel** to move the countdown and pointer to the next display. Click again to keep cycling. Move the pointer off the panel to start the countdown on the display you want to record.

**Record part of a display** — Hover over the countdown and click **Select area** (the viewfinder beside the display switcher or **Cancel**). Drag a rectangle anywhere on that display. The countdown stays paused while you adjust the frame, and the toolbar shows the output size in pixels.

- Pinch around the pointer to zoom in up to 16×, then scroll with two fingers to pan. Zoom uses a still preview of the display. Pinch back to 1× to see the live desktop again. Zooming and panning leave the recording frame unchanged.
- Drag a corner or edge to resize down to individual display pixels. Drag inside the frame to move it or outside to draw a new frame.
- Open **Free** and choose **16:9**, **1:1**, or **9:16**. The frame shrinks to fit the chosen shape while keeping its top-left corner fixed. Dragging a handle returns to free resizing.
- Click **Apply** or press **Return** to return to the centered countdown. Hover to pause, change audio, or click the yellow viewfinder to edit the same frame.
- Click **×** or press **Esc** in the editor to clear the area and return to the countdown with the whole display selected. To cancel recording altogether, click **Cancel** in the countdown.

The area applies only to this recording. Switching displays clears it. **Disable video** hides the viewfinder and ignores the crop for MP3. Turning video back on restores the selection.

The centered glass widens while the three red countdown segments travel upward and merge into the Cancel button. Moving away reverses the same motion smoothly, returning the segments to the countdown. macOS Reduce Motion makes the change immediate.

Below the audio controls, hover **Settings** to expand its settings downward. The folded row has a down caret on each side; the carets disappear when expanded. Clicking Settings also toggles it. **Choose folder…** opens the standard macOS folder dialog; the selected folder becomes the destination for this recording and future launches. The countdown stays paused while the dialog is open, and cancelling the dialog keeps the previous choice. **Use default** restores `~/Documents`. The folder path is saved locally using Foundation's `UserDefaults`. MP4 and MP3 files are written directly into that folder, with the same collision-safe filenames.

- The **red dot** means recording. Click it with either mouse button or press **⌘⌥⇧D** to stop.
- The **orange dot** means starting or saving. A stop during startup cancels capture or stops it as soon as startup completes.
- Once the recording is saved, the **destination panel** takes keyboard focus. Press **↑** or **↓** once, or click a row. Press **Q** or click the red trash button at the top right to move the file to the Trash immediately. Press **Esc** or click **×** to keep it. These shortcuts work only in this panel. Click the green menu bar dot to bring the panel back into focus.
- **Files:** local timestamps such as `2026-10-27_10-45-12-345.mp4`. Collisions receive `-2`, `-3`, etc.; existing recordings are preserved.

In video mode, the app records the **selected display or area and the cursor**, with optional **Mac audio and microphone**, at up to 30 fps in SDR. The countdown starts on the main display. Retina resolution is preserved up to a 3840 × 2160 bounding box. Larger, portrait, and ultrawide frames are scaled proportionally to fit. The menu bar is recorded only if it falls inside the captured region. macOS may also show its own capture indicator or permission reminders.

## Install Video Editor (optional)

[Video Editor](https://github.com/nagy135/video-editor) is a separate macOS app for trimming, cropping, and changing playback speed. It preserves the original recording. You can trim both MP4 and MP3 recordings.

The editor requires macOS 15 or later and Xcode 16 or later with Swift 6 and the command line tools. In Terminal, start in the folder where you want to keep the editor's source code and run the following commands.

```sh
git clone https://github.com/nagy135/video-editor.git
cd video-editor
./scripts/install.sh
```

The installer builds `/Applications/Video Editor.app` and leaves it closed. Press **↓** in the destination panel to open the recording in a new editor instance.

The recorder finds the editor by bundle identifier or in `/Applications` or `~/Applications`. No AppleScript, Accessibility, or Automation permission is required. If the editor is missing or fails to launch, Finder reveals the original recording and the recorder shows an error.

For standalone editing, run `"/Applications/Video Editor.app/Contents/MacOS/VideoEditor" /path/to/video.mp4`. See the editor repository for trimming, speed curves, zoom, scrubbing, and export controls.

## How it saves audio and video

Audio-only mode attaches only the selected audio outputs to ScreenCaptureKit. It still uses the app’s Screen & System Audio Recording permission. The recorder converts incoming audio to 48 kHz stereo, aligns the sources by timestamp, and writes a 192 kbps MP3 using [SwiftMP3](https://github.com/mierau/swift-mp3). Swift Package Manager fetches the encoder at build time. No video frames are written or passed to the encoder.

`SCStream` captures the display. For an area recording, `SCStreamConfiguration.sourceRect` limits capture to the selected rectangle before encoding. On macOS 15+, `SCRecordingOutput` handles live encoding and file writing with `videoCodecType = .h264` and `outputFileType = .mp4`. It is attached **before** starting capture so the first frame is included.

Stopping calls `stopCapture()`. The app retains the capture objects until `recordingOutputDidFinishRecording`, which signals that the MP4 is ready. Finalization takes a short time; there is no post-recording transcode. Force Quit, a crash, or power loss can leave an incomplete MP4. On errors, any partial file is retained, and the app shows the error rather than claiming it saved successfully.

See [the research notes](docs/research.md) for API choices and Apple sources.

## Develop and verify

```sh
swift test
./scripts/build.sh
"dist/Mac Screen Recorder.app/Contents/MacOS/MacScreenRecorder" --check-permission
```

`--check-permission` prints the current permission status and exits without requesting access or recording. Permissions observed from a terminal can differ from a Finder launch; test the installed app as well.

Once permissions are granted, this shows the normal countdown, records a three-second smoke-test clip into the normal destination, opens Finder, and exits after finalization:

```sh
open -W "dist/Mac Screen Recorder.app" --args --smoke-test
```

Check the resulting `.mp4` in QuickTime or, optionally, with `ffprobe`. Also test a normal launch followed by the global shortcut and another launch followed by a dot click. Confirm that the dot disappears only after saving, each file plays through its end, and repeated stop presses do not interrupt finalization.

To exercise the trim destination automatically after a three-second recording, use `--smoke-test-trim` instead of `--smoke-test`. This creates a real MP4 and opens Video Editor with it. The stop shortcut also cancels the startup countdown without opening an editor or creating a recording.

To verify the separate editor handoff without recording the desktop (requires Video Editor installed and an existing MP4 or MP3):

```sh
xcrun swiftc -parse-as-library Sources/MacScreenRecorder/VideoEditorLauncher.swift scripts/test-editor-handoff.swift -o dist/test-editor-handoff
./dist/test-editor-handoff "/path/to/recording.mp3"
```

The shortcut check verifies registration, event routing, cleanup, a simulated conflict and keyboard focus in the destination panel. It uses app-local events without recording the desktop. Run it while the recorder is stopped:

```sh
xcrun swiftc -parse-as-library Sources/MacScreenRecorder/{GlobalShortcut,RecordingDestinationPanel}.swift scripts/test-shortcuts.swift -o dist/test-shortcuts
./dist/test-shortcuts
```

Swift tests encode and decode generated tones for all three audio-only combinations. They also cover filename collisions, folder errors, encoder-safe capture dimensions, and countdown pauses/resets across hover and permission changes. The native HUD check exercises the actual tracking-event handlers, switches, repeated restarts, cancellation, and hide delay without recording the desktop:

```sh
./scripts/test-countdown.sh
```

Use `./scripts/test-countdown.sh --area-only` to exercise simulated pinch and pan gestures, pixel-level resizing, aspect ratios, applying, reopening and clearing a crop, and display removal without recording the desktop.

The HUD check saves images in `dist/` for layout inspection and checks the red-segment morph, Cancel capsule alignment, top-anchored resizing, rapid reversals, and Reduce Motion, including changes during an animation. It also checks Settings hover/reversal, folder selection/cancellation/reset, and countdown pausing while choosing a folder. Add `--capture-window` to save composited HUD-only screenshots when screen-recording permission is already available. Folder and microphone permission responses are simulated; folder tests use isolated preference suites and do not change your saved destination or macOS permissions. These checks do not replace a real recording test with macOS permission granted. To check audio manually, record with each combination of switches, play a sound for Mac audio, speak into the microphone, and confirm playback includes only the sources you enabled.

For a three-second capture through the production recorder without opening Finder, run `./scripts/test-audio-recording.sh` (audio off), add `--system-audio`, add `--microphone`, or add both. Add `--disable-video` with at least one audio source for MP3. The script writes a real recording and prints its path. Set `TEST_OUTPUT_DIRECTORY` to choose an isolated test folder. Microphone checks require permission already granted to the launching context; they do not request it.

The build script packages a standalone `.app` with a camera icon in `dist/`. No Xcode project generator is required; `Package.swift` can also be opened in Xcode.

## Measure startup delay

Run a short recording with opt-in monotonic timing diagnostics:

```sh
"/Applications/Mac Screen Recorder.app/Contents/MacOS/MacScreenRecorder" --measure-startup --smoke-test 2> dist/startup-timing.log
```

Each `STARTUP_TIMING` line contains JSON with a stage and elapsed milliseconds since app entry. Stages cover launch, permission, content discovery, countdown visibility, the 150 ms hide delay, output setup, capture startup, the first complete frame's arrival, and the native recording-start callback. This command creates a normal three-second clip and opens Finder afterward.

Normal launches do not enable timing logs or the diagnostic frame observer. The first-frame measurement is callback arrival time, not a measurement of when pixels reached the display or were committed to disk. The recording-start callback is measured separately from `startCapture()` returning. See [the measured startup report](docs/startup-timing.md) for results and limitations.

## Permission continuity across updates

Local builds create a **persistent, app-specific signing certificate** once and reuse it. The private key is stored in a dedicated Keychain under `~/Library/Application Support/Mac Screen Recorder/Signing`, outside the repository. The directory and its password file are restricted to your user. The key's access controls authorize `/usr/bin/codesign` and configure the Apple signing partitions so subsequent builds do not need a Keychain approval dialog. Setup trusts this certificate for **code signing only**, in your user's trust settings. It does not change TLS trust, system roots, or Gatekeeper policy.

Every build keeps the same bundle identifier and a designated requirement pinned to that certificate. The installer checks that the installed app and update satisfy each other's requirements before replacing the app at its fixed `/Applications` path. It refuses a mismatched signer, leaves an active recording alone, and restores the old app if replacement fails.

Grant screen-recording permission once to the installed app. Updates installed with `./scripts/install.sh` preserve its signing identity, avoiding the changing-build identity that causes repeated authorization. Migrating from the old ad-hoc build may require one new grant. **Keep the Signing directory**: losing it or switching signing certificates can require permission again. Back it up securely with your Mac; never commit it or upload it to GitHub.

macOS retains control over first-use consent, revoked permissions, and periodic screen-recording reminders; the app cannot guarantee that the operating system will never show a prompt. See [Apple's designated-requirement explanation](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

Set `SIGNING_IDENTITY` to use your own existing certificate instead. `SIGNING_IDENTITY=- ./scripts/build.sh` produces an ad-hoc test artifact; the installer rejects it. Public binary distribution should use Developer ID signing and notarization. The default certificate is local to this Mac and is not an Apple Developer ID.

GitHub Actions runs tests, builds the app on macOS, and uploads a zipped app artifact. Downloaded ad-hoc builds may be blocked by Gatekeeper; building locally is the supported initial installation path.

Editor code and its media export tests live in the separate `video-editor` repository.
