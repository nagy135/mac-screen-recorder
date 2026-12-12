import Foundation

/// Compiles alongside the production launcher; does not record the screen.
@main
struct EditorHandoffCheck {
    @MainActor
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            throw NSError(domain: "EditorHandoffCheck", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Pass an existing video path"])
        }
        let video = URL(fileURLWithPath: CommandLine.arguments[1])
        guard FileManager.default.fileExists(atPath: video.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try await VideoEditorLauncher.open(video)
        print("Opened Video Editor with argument: \(video.path)")
    }
}
