import Foundation

/// Small, device-local preferences; recordings themselves remain ordinary files.
public final class RecordingPreferences {
    private let defaults: UserDefaults
    public let defaultOutputDirectory: URL
    private let outputDirectoryKey = "recordingOutputDirectory"

    public init(defaults: UserDefaults = .standard,
                defaultOutputDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Documents", isDirectory: true)) {
        self.defaults = defaults
        self.defaultOutputDirectory = defaultOutputDirectory
    }

    public var outputDirectory: URL {
        get {
            guard let path = defaults.string(forKey: outputDirectoryKey), !path.isEmpty else {
                return defaultOutputDirectory
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set {
            defaults.set(newValue.standardizedFileURL.path, forKey: outputDirectoryKey)
        }
    }

    public var usesDefaultOutputDirectory: Bool {
        defaults.string(forKey: outputDirectoryKey) == nil
    }

    public func resetOutputDirectory() {
        defaults.removeObject(forKey: outputDirectoryKey)
    }
}
