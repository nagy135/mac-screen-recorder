# Local deployment

- Deploy on the local Mac, `Viktor-Mac`, from `/Users/Viktor/Code/mac-screen-recorder`. The app uses that Mac's display, screen-recording permission, and persistent signing identity.
- The checkout tracks `origin/main` on GitHub through `git@github.com:nagy135/mac-screen-recorder.git`. Push the intended commit to `origin/main` directly. On the Mac, run `git pull --ff-only origin main` and verify the checked-out revision with `git rev-parse HEAD`.
- Run `swift test` and `./scripts/test-countdown.sh` from the checkout. Once the recorder is idle, run `./scripts/install.sh` as the local user. The installer builds and signs the app, installs it in `/Applications/Mac Screen Recorder.app`, and registers it with LaunchServices.
- Verify the installed signature with `codesign --verify --strict "/Applications/Mac Screen Recorder.app"`. Compare the executables with `cmp "dist/Mac Screen Recorder.app/Contents/MacOS/MacScreenRecorder" "/Applications/Mac Screen Recorder.app/Contents/MacOS/MacScreenRecorder"`.
- The app runs on demand. The installer leaves it closed because opening it begins a recording countdown. Keep the existing signing identity so updates retain their macOS permissions.
