// SPDX-License-Identifier: AGPL-3.0-or-later
import AppKit
import UserNotifications

/// A queue entry as stored in `queue.json`. Plain strings and numbers, so the file stays readable.
struct SavedJob: Codable {
    var path: String
    var preset: String
    var format: String
    var sampleRate: Int
    var destination: String?
    var audioTrack: Int
    var downmix: String
    var shifts: Int
    var overlap: Double
    var outcome: String  // waiting, done or failed
    var folder: String?
    var seconds: Int?
    var message: String?

    @MainActor init(_ job: Job) {
        let o = job.options
        path = job.url.path
        preset = o.preset.rawValue
        format = o.format.rawValue
        sampleRate = o.sampleRate
        destination = o.destination?.path
        audioTrack = o.audioTrack
        downmix = o.downmix.rawValue
        shifts = o.shifts
        overlap = o.overlap
        switch job.state {
        case .done(let folder, let seconds):
            outcome = "done"; self.folder = folder.path; self.seconds = seconds
        case .failed(let text):
            outcome = "failed"; message = text
        case .waiting, .running:
            outcome = "waiting"  // a job that was running when the app quit starts over
        }
    }

    @MainActor func makeJob() -> Job {
        let job = Job(url: URL(filePath: path))
        var o = job.options
        o.preset = Preset(rawValue: preset) ?? o.preset
        o.format = OutputFormat(rawValue: format) ?? o.format
        o.sampleRate = o.format.sampleRates.contains(sampleRate) ? sampleRate : o.sampleRate
        o.destination = destination.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? o.destination
        o.audioTrack = audioTrack
        o.downmix = Downmix(rawValue: downmix) ?? .standard
        o.shifts = shifts
        o.overlap = overlap
        job.options = o
        switch outcome {
        case "done":
            job.state = .done(folder: URL(filePath: folder ?? destination ?? "/", directoryHint: .isDirectory), seconds: seconds ?? 0)
        case "failed":
            job.state = .failed(message ?? "Failed.")
        default:
            break
        }
        return job
    }
}

/// Removes the hidden `.stemseparator-<uuid>` work folders a crash or force quit can leave behind.
enum WorkFolders {
    static let usedKey = "usedDestinations"
    /// A folder something wrote to more recently than this may belong to another running copy of the app.
    static let minimumAge: TimeInterval = 600

    static func remember(_ destination: URL) {
        var used = UserDefaults.standard.stringArray(forKey: usedKey) ?? []
        used.removeAll { $0 == destination.path }
        used.insert(destination.path, at: 0)
        UserDefaults.standard.set(Array(used.prefix(25)), forKey: usedKey)
    }

    static var rememberedDestinations: [String] { UserDefaults.standard.stringArray(forKey: usedKey) ?? [] }

    static func isWorkFolder(_ name: String) -> Bool {
        name.wholeMatch(of: /\.stemseparator-[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}/) != nil
    }

    static func sweep(_ destinations: [String]) {
        let files = FileManager.default
        let cutoff = Date().addingTimeInterval(-minimumAge)
        for path in Set(destinations) {
            guard let names = try? files.contentsOfDirectory(atPath: path) else { continue }
            for name in names where isWorkFolder(name) {
                let url = URL(filePath: path, directoryHint: .isDirectory).appending(path: name, directoryHint: .isDirectory)
                // Only real directories: never follow a link somewhere else.
                guard (try? files.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory,
                      newestChange(in: url) < cutoff else { continue }
                do {
                    try files.removeItem(at: url)
                    log("Removed leftover work folder \(url.path)")
                } catch {
                    log("Could not remove \(url.path): \(error.localizedDescription)")
                }
            }
        }
    }

    private static func newestChange(in folder: URL) -> Date {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        var newest = (try? folder.resourceValues(forKeys: keys).contentModificationDate) ?? .now
        if let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) {
            for case let url as URL in items {
                if let date = try? url.resourceValues(forKeys: keys).contentModificationDate, date > newest { newest = date }
            }
        }
        return newest
    }

    private static func log(_ line: String) {
        let file = Toolchain.logs.appending(path: "cleanup.log")
        try? FileManager.default.createDirectory(at: Toolchain.logs, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: .now)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            try? handle.write(contentsOf: Data("\(stamp) \(line)\n".utf8))
            try? handle.close()
        } else {
            try? Data("\(stamp) \(line)\n".utf8).write(to: file)
        }
    }
}

@MainActor
enum Notifier {
    static var enabled: Bool { UserDefaults.standard.object(forKey: DefaultsKey.notify) as? Bool ?? true }

    /// Asks macOS for permission the first time a queue starts. The system shows its own prompt.
    static func requestPermission() {
        guard enabled else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Only when the user is not looking at the app.
    static func queueFinished(succeeded: Int, failed: Int) {
        guard enabled, !NSApp.isActive, succeeded + failed > 0 else { return }
        NSApp.requestUserAttention(.informationalRequest)
        let content = UNMutableNotificationContent()
        content.title = "Stem Separator"
        let files = succeeded == 1 ? "1 file" : "\(succeeded) files"
        content.body = failed == 0 ? "\(files) finished." : "\(files) finished, \(failed) failed."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// Sizes shown in Settings → Storage.
struct StorageUsage: Sendable {
    var engine: Int64
    var models: Int64
    var logs: Int64

    static func measure() -> StorageUsage {
        let tools = Toolchain.current
        return StorageUsage(
            engine: [tools.pythonInstallDir, tools.venv, tools.uvCache].reduce(0) { $0 + size(of: $1) },
            models: size(of: tools.models),
            logs: size(of: Toolchain.logs))
    }

    private static func size(of folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in items {
            total += Int64((try? url.resourceValues(forKeys: Set(keys)).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}
