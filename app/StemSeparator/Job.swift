// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

enum Preset: String, CaseIterable, Identifiable, Sendable {
    case music4, music4Best, music6, karaoke, movieVoices

    var id: Self { self }

    var label: String {
        switch self {
        case .music4: "Music, 4 stems"
        case .music4Best: "Music, 4 stems (best)"
        case .music6: "Music, 6 stems"
        case .karaoke: "Karaoke"
        case .movieVoices: "Movie / TV: voices"
        }
    }

    var model: String {
        switch self {
        case .music4: "htdemucs"
        case .music6: "htdemucs_6s"
        case .music4Best, .karaoke, .movieVoices: "htdemucs_ft"
        }
    }

    var twoStems: String? {
        switch self {
        case .karaoke, .movieVoices: "vocals"
        default: nil
        }
    }
}

enum OutputFormat: String, CaseIterable, Identifiable, Sendable {
    case wav16, wav24, wav32, flac, aiff, mp3, aac

    var id: Self { self }

    var label: String {
        switch self {
        case .wav16: "WAV 16-bit"
        case .wav24: "WAV 24-bit"
        case .wav32: "WAV 32-bit float"
        case .flac: "FLAC 24-bit"
        case .aiff: "AIFF 24-bit"
        case .mp3: "MP3 320 kbps"
        case .aac: "AAC 256 kbps"
        }
    }

    var fileExtension: String {
        switch self {
        case .wav16, .wav24, .wav32: "wav"
        case .flac: "flac"
        case .aiff: "aiff"
        case .mp3: "mp3"
        case .aac: "m4a"
        }
    }

    var codecArguments: [String] {
        switch self {
        case .wav16: ["-c:a", "pcm_s16le", "-rf64", "auto"]
        case .wav24: ["-c:a", "pcm_s24le", "-rf64", "auto"]
        case .wav32: ["-c:a", "pcm_f32le", "-rf64", "auto"]
        case .flac: ["-c:a", "flac", "-sample_fmt", "s32", "-bits_per_raw_sample", "24"]
        case .aiff: ["-c:a", "pcm_s24be"]
        case .mp3: ["-c:a", "libmp3lame", "-b:a", "320k"]
        case .aac: ["-c:a", "aac", "-b:a", "256k"]
        }
    }

    var sampleRates: [Int] {
        self == .mp3 ? [44100, 48000] : [44100, 48000, 88200, 96000]
    }
}

/// How a surround source is mixed down to the stereo the separation model needs.
enum Downmix: String, CaseIterable, Identifiable, Sendable {
    case standard, centre
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: "Standard stereo downmix"
        case .centre: "Centre channel only (dialogue)"
        }
    }
    var explanation: String {
        switch self {
        case .standard: "Front channels at full level, centre and surrounds 3 dB lower (ITU-R BS.775). The low-frequency channel is left out."
        case .centre: "Uses only the centre channel, where films and TV put most dialogue, and plays it on both sides. Best for pulling out voices."
        }
    }
}

struct JobOptions: Equatable, Sendable {
    var preset: Preset
    var format: OutputFormat
    var sampleRate: Int
    /// Nil until the user has chosen a folder. The app never picks one itself.
    var destination: URL?
    var audioTrack = 0
    var downmix = Downmix.standard
    var shifts = 1
    var overlap = 0.25

    static func defaults() -> JobOptions {
        let store = UserDefaults.standard
        let format = store.string(forKey: DefaultsKey.format).flatMap(OutputFormat.init) ?? .wav24
        let rate = store.integer(forKey: DefaultsKey.sampleRate)
        let preset = store.string(forKey: DefaultsKey.preset).flatMap(Preset.init) ?? .music6
        return JobOptions(
            preset: preset, format: format,
            sampleRate: format.sampleRates.contains(rate) ? rate : 44100,
            destination: DefaultsKey.chosenDestination)
    }
}

enum DefaultsKey {
    static let preset = "defaultPreset"
    static let format = "defaultFormat"
    static let sampleRate = "defaultSampleRate"
    static let destination = "defaultDestination"
    static let notify = "notifyWhenFinished"

    /// The folder the user chose for results, if they have chosen one.
    static var chosenDestination: URL? {
        guard let path = UserDefaults.standard.string(forKey: destination), !path.isEmpty else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }
}

struct MediaInfo: Sendable {
    var duration: String?
    var audioTracks: [String]
    /// Channel count per audio track, when ffmpeg named the layout.
    var channelCounts: [Int?] = []
}

enum JobState: Equatable {
    case waiting
    case running(stage: String, fraction: Double)
    case done(folder: URL, seconds: Int)
    case failed(String)
}

@MainActor @Observable
final class Job: Identifiable {
    let id = UUID()
    let url: URL
    var options: JobOptions
    var info: MediaInfo?
    var state: JobState = .waiting

    init(url: URL) {
        self.url = url
        self.options = .defaults()
    }

    var isRunning: Bool {
        if case .running = state { true } else { false }
    }
}
