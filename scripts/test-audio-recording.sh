#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Exercise the same optimized live encoder as the installed app.
swift build -c release
binary_directory="$(swift build -c release --show-bin-path)"
if [ -f "$binary_directory/RecorderCore.o" ]; then
    core_objects=("$binary_directory"/{RecorderCore,AudioRecording,SwiftMP3}.o)
else
    core_objects=("$binary_directory"/{RecorderCore,AudioRecording,SwiftMP3}.build/*.o)
fi
mkdir -p dist
xcrun swiftc -parse-as-library -I "$binary_directory" -I "$binary_directory/Modules" \
    "${core_objects[@]}" Sources/MacScreenRecorder/Recorder.swift \
    Sources/MacScreenRecorder/StartupTiming.swift scripts/test-audio-recording.swift -o dist/test-audio-recording
./dist/test-audio-recording "$@"
