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
            info.channelCounts.append(channelCount(inStreamDescription: String(match.2)))
        }
        return info
    }

    /// Reads the channel layout out of a description like "aac, 48000 Hz, 5.1(side), fltp".
    static func channelCount(inStreamDescription text: String) -> Int? {
        guard let match = text.firstMatch(of: /Hz, ([^,]+)/) else { return nil }
        let layout = String(match.1).trimmed
        if let n = layout.firstMatch(of: /^(\d+) channels/).flatMap({ Int($0.1) }) { return n }
        let known = [
            "mono": 1, "stereo": 2, "2.1": 3, "3.0": 3, "quad": 4, "4.0": 4, "5.0": 5, "5.1": 6, "6.1": 7, "7.1": 8,
        ]
        let base = layout.split(separator: "(").first.map(String.init) ?? layout
        return known[base]
    }

    /// The ffmpeg audio filter that mixes `channels` down to stereo, or nil to leave it to ffmpeg's `-ac 2`.
    /// Channel numbers follow the standard WAV/ffmpeg order: FL FR FC LFE then the surrounds.
    /// Both layouts the app sees most (5.1 and 7.1) are written out, so no level is changed behind the user's back.
    static func downmixFilter(channels: Int?, mode: Downmix) -> String? {
        guard let channels, channels == 6 || channels == 8 else { return nil }
        let c = 0.707
        switch mode {
        case .centre:
            return "pan=stereo|c0=c2|c1=c2"
        case .standard:
            if channels == 6 {
                return "pan=stereo|c0=c0+\(c)*c2+\(c)*c4|c1=c1+\(c)*c2+\(c)*c5"
            }
            // 7.1: back and side pairs share the surround share (0.5 each, 3 dB below one pair at 0.707).
            return "pan=stereo|c0=c0+\(c)*c2+0.5*c4+0.5*c6|c1=c1+\(c)*c2+0.5*c5+0.5*c7"
        }
    }

    static func decode(_ input: URL, track: Int, channels: Int? = nil, downmix: Downmix = .standard, to output: URL) async throws {
        var arguments = ["-v", "error", "-y", "-i", input.path, "-map", "0:a:\(track)", "-vn"]
        if let filter = downmixFilter(channels: channels, mode: downmix) { arguments += ["-af", filter] }
        arguments += ["-ac", "2", "-ar", "44100", "-c:a", "pcm_f32le", "-rf64", "auto", output.path]
        let (status, log) = try await run(arguments)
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
