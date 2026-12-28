import Foundation

/// Compiles alongside the production launcher; does not record the screen.
@main
struct EditorHandoffCheck {
    @MainActor
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            throw NSError(domain: "EditorHandoffCheck", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Pass an existing recording path"])
        }
        let recording = URL(fileURLWithPath: CommandLine.arguments[1])
        guard FileManager.default.fileExists(atPath: recording.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try await VideoEditorLauncher.open(recording)
        print("Opened Video Editor with argument: \(recording.path)")
    }
}
