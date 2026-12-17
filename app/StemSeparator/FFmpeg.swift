// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

struct StemError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum FFmpeg {
    /// Runs ffmpeg and returns its exit status and stderr. Cancelling the task stops ffmpeg.
    private static func run(_ arguments: [String]) async throws -> (Int32, String) {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = Toolchain.current.ffmpeg
        process.arguments = ["-nostdin", "-hide_banner"] + arguments
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // Read while the process runs, so a full pipe can never block it.
        let reader = Task.detached { (try? pipe.fileHandleForReading.readToEnd()) ?? Data() }
        let status: Int32
        do {
            status = try await withTaskCancellationHandler {
                try await process.runUntilExit()
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
        } catch {
            throw StemError("Could not start ffmpeg: \(error.localizedDescription)")
        }
        let log = String(decoding: await reader.value, as: UTF8.self)
        try Task.checkCancellation()
        return (status, log)
    }

    static func probe(_ url: URL) async throws -> MediaInfo {
        // Without an output file ffmpeg exits non-zero, but prints the stream list.
        let (_, log) = try await run(["-i", url.path])
        var info = MediaInfo(duration: nil, audioTracks: [])
        if let match = log.firstMatch(of: /Duration: (\d+):(\d+):(\d+)/),
           let h = Int(match.1), let m = Int(match.2), let s = Int(match.3) {
            info.duration = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
        }
        for match in log.matches(of: /Stream #0:\d+(?:\[\w+\])?(?:\((\w+)\))?: Audio: ([^\n]+)/) {
            let language = match.1.map { "\($0) · " } ?? ""
            info.audioTracks.append("\(info.audioTracks.count + 1): \(language)\(match.2)")
        }
        return info
    }

    static func decode(_ input: URL, track: Int, to output: URL) async throws {
        let (status, log) = try await run([
            "-v", "error", "-y", "-i", input.path, "-map", "0:a:\(track)", "-vn",
            "-ac", "2", "-ar", "44100", "-c:a", "pcm_f32le", "-rf64", "auto", output.path,
        ])
        guard status == 0 else { throw StemError("Could not read the audio: \(log.trimmed)") }
    }

    static func encode(_ input: URL, peak: Double, options: JobOptions, to output: URL) async throws {
        var arguments = ["-v", "error", "-y", "-i", input.path]
        // Integer and lossy formats clip above full scale, so scale the stem down first.
        if options.format != .wav32, peak * 1.01 > 1 {
            arguments += ["-af", "volume=\(1 / (peak * 1.01))"]
        }
        arguments += ["-ar", String(options.sampleRate)] + options.format.codecArguments + [output.path]
        let (status, log) = try await run(arguments)
        guard status == 0 else { throw StemError("Could not write \(output.lastPathComponent): \(log.trimmed)") }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
