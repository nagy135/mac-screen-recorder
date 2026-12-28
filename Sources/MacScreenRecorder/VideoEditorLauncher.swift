import AppKit

/// The editor is a separate app; no editing or exporting code runs in the recorder.
enum VideoEditorLauncher {
    @MainActor
    static func open(_ recording: URL) async throws {
        let workspace = NSWorkspace.shared
        let locations = [
            URL(fileURLWithPath: "/Applications/Video Editor.app", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/Video Editor.app", isDirectory: true),
        ]
        guard let application = workspace.urlForApplication(withBundleIdentifier: "com.nagy135.video-editor")
            ?? locations.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw OpenError.notInstalled
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [recording.path]
        _ = try await workspace.openApplication(at: application, configuration: configuration)
    }

    private enum OpenError: LocalizedError {
        case notInstalled
        var errorDescription: String? {
            "Install Video Editor from https://github.com/nagy135/video-editor, then open the saved recording."
        }
    }
}
