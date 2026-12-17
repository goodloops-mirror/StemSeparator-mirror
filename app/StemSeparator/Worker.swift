// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

struct Stem: Decodable, Sendable {
    var name: String
    var path: String
    var peak: Double
}

/// Client for worker/stem_worker.py. One instance serves one queue run, one job at a time.
actor Worker {
    private struct Event: Decodable {
        var event: String
        var message: String?
        var fraction: Double?
        var device: String?
        var stems: [Stem]?
    }

    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()

    static let logURL = Toolchain.logs.appending(path: "worker.log")

    private func start() async throws {
        if let process, process.isRunning { return }
        let tools = Toolchain.current
        guard FileManager.default.isExecutableFile(atPath: tools.python.path) else {
            throw StemError("The separation engine is not installed.")
        }
        let process = Process()
        process.executableURL = tools.python
        process.arguments = ["-B", "-u", tools.worker.path, "--models", tools.models.path]
        process.environment = tools.processEnvironment()
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout

        let files = FileManager.default
        try files.createDirectory(at: Self.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep the previous log: after a crash it is the only explanation of what went wrong.
        let previous = Self.logURL.deletingLastPathComponent().appending(path: "worker.previous.log")
        try? files.removeItem(at: previous)
        try? files.moveItem(at: Self.logURL, to: previous)
        files.createFile(atPath: Self.logURL.path, contents: nil)
        process.standardError = try FileHandle(forWritingTo: Self.logURL)

        do {
            try process.run()
        } catch {
            throw StemError("Could not start Python: \(error.localizedDescription)")
        }
        self.process = process
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        buffer = Data()
        guard try await nextEvent().event == "ready" else {
            throw StemError("The separation engine did not start correctly.")
        }
    }

    private func nextEvent() async throws -> Event {
        guard let output else { throw CancellationError() }
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                return try JSONDecoder().decode(Event.self, from: line)
            }
            let chunk = await Task.detached { output.availableData }.value
            try Task.checkCancellation()
            if chunk.isEmpty {
                throw StemError("The separation engine stopped unexpectedly. See \(Self.logURL.path)")
            }
            buffer.append(chunk)
        }
    }

    private func request(
        _ command: [String: Any], progress: @escaping @Sendable (Double) async -> Void
    ) async throws -> Event {
        try await withTaskCancellationHandler {
            try await start()
            try Task.checkCancellation()
            var line = try JSONSerialization.data(withJSONObject: command)
            line.append(0x0A)
            try input?.write(contentsOf: line)
            while true {
                let event = try await nextEvent()
                switch event.event {
                case "progress": await progress(event.fraction ?? 0)
                case "done": return event
                case "error": throw StemError(event.message ?? "Separation failed.")
                default: break
                }
            }
        } onCancel: {
            Task { await self.stop() }
        }
    }

    func separate(
        input source: URL, into directory: URL, options: JobOptions,
        progress: @escaping @Sendable (Double) async -> Void
    ) async throws -> [Stem] {
        var command: [String: Any] = [
            "cmd": "separate", "id": UUID().uuidString,
            "input": source.path, "out": directory.path,
            "model": options.preset.model, "shifts": options.shifts, "overlap": options.overlap,
            "device": Toolchain.current.preferredDevice,
        ]
        if let two = options.preset.twoStems { command["two_stems"] = two }
        return try await request(command, progress: progress).stems ?? []
    }

    /// Runs the model on a few seconds of synthetic audio. Returns the device that was used.
    func selfTest(model: String, device: String) async throws -> String {
        let event = try await request(
            ["cmd": "selftest", "id": UUID().uuidString, "model": model, "device": device], progress: { _ in })
        return event.device ?? "cpu"
    }

    func stop() {
        process?.terminate()
        process = nil
        input = nil
        output = nil
    }
}
