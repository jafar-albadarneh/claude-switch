import Foundation

/// Append-only file logger for diagnosing add-account behavior. We write here
/// during flows that involve real subprocesses + Keychain because their failures
/// can't be reproduced from unit tests.
public final class DiagnosticLog {
    private let url: URL
    private let queue = DispatchQueue(label: "ClaudeSwitch.DiagnosticLog")
    private let fileManager: FileManager

    public init(at url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
    }

    public func log(_ message: String) {
        queue.sync {
            let line = "[\(Self.timestamp())] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            ensureParentDir()
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    public var path: String { url.path }

    private func ensureParentDir() {
        let parent = url.deletingLastPathComponent()
        try? fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
    }

    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
