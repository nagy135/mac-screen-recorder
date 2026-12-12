// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacScreenRecorder",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "MacScreenRecorder", targets: ["MacScreenRecorder"])],
    dependencies: [
        .package(url: "https://github.com/mierau/swift-mp3.git", exact: "1.0.0"),
    ],
    targets: [
        .target(name: "AudioRecording", dependencies: [
            .product(name: "SwiftMP3", package: "swift-mp3"),
        ]),
        .target(name: "RecorderCore"),
        .executableTarget(name: "MacScreenRecorder", dependencies: ["RecorderCore", "AudioRecording"]),
        .testTarget(name: "RecorderCoreTests", dependencies: ["RecorderCore", "AudioRecording"]),
    ]
)
