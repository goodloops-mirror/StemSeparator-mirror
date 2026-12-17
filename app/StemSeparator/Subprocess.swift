// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

enum Subprocess {
    /// Runs a command, sending each line of combined output to `onLine` and to `log`.
    /// Cancelling the task terminates the process.
    static func run(
        _ executable: URL, _ arguments: [String], environment: [String: String],
        log: FileHandle?, onLine: @escaping @Sendable (String) -> Void
    ) async throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw StemError("Could not start \(executable.lastPathComponent): \(error.localizedDescription)")
        }
        let status = await withTaskCancellationHandler {
            await Task.detached {
                var pending = Data()
                func emit(_ bytes: Data) {
                    let text = String(decoding: bytes, as: UTF8.self).trimmed
                    guard !text.isEmpty else { return }
                    try? log?.write(contentsOf: Data((text + "\n").utf8))
                    onLine(text)
                }
                while let chunk = try? pipe.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty {
                    pending.append(chunk)
                    // Progress bars redraw with carriage returns, so both end a line.
                    while let end = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                        emit(pending[pending.startIndex..<end])
                        pending.removeSubrange(pending.startIndex...end)
                    }
                }
                emit(pending)
                process.waitUntilExit()
                return process.terminationStatus
            }.value
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()
        guard status == 0 else {
            throw StemError("\(executable.lastPathComponent) failed (exit code \(status)).")
        }
    }
}
