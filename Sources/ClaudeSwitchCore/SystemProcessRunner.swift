import Foundation

/// Real `ProcessRunner` that launches subprocesses via Foundation `Process`.
/// Reads stdout and stderr concurrently to avoid deadlocking on a full pipe
/// buffer when the child writes a lot to one stream.
public final class SystemProcessRunner: ProcessRunner {
    public init() {}

    public func run(_ executable: String, args: [String]) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // Redirect stdin to /dev/null so children see EOF immediately rather than
        // inheriting whatever the GUI app's stdin happens to be.
        process.standardInput = FileHandle(forReadingAtPath: "/dev/null")

        do {
            try process.run()
        } catch {
            return ProcessResult(
                exitCode: -1, stderr: Data("Process.run failed: \(error)".utf8))
        }

        let group = DispatchGroup()
        var stdoutData = Data()
        var stderrData = Data()
        let queue = DispatchQueue.global(qos: .userInitiated)

        group.enter()
        queue.async {
            stdoutData = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
            group.leave()
        }
        group.enter()
        queue.async {
            stderrData = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
            group.leave()
        }
        group.wait()
        process.waitUntilExit()
        return ProcessResult(
            exitCode: process.terminationStatus,
            stdout: stdoutData, stderr: stderrData)
    }
}
