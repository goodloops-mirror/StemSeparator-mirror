// SPDX-License-Identifier: AGPL-3.0-or-later
import AppKit
import UniformTypeIdentifiers

@MainActor @Observable
final class QueueStore {
    var jobs: [Job] = []
    var selection: Job.ID?
    private var task: Task<Void, Never>?
    private let models: ModelStore

    init(models: ModelStore) { self.models = models }

    var isRunning: Bool { task != nil }
    var canStart: Bool { task == nil && jobs.contains { $0.state == .waiting } }
    var selectedJob: Job? { jobs.first { $0.id == selection } }

    static let extensions: Set<String> = [
        "wav", "flac", "mp3", "m4a", "aac", "aif", "aiff", "ogg", "opus", "wma", "caf",
        "mp4", "mkv", "mov", "avi", "m4v", "webm",
    ]

    func add(_ urls: [URL]) {
        for url in urls.flatMap(Self.expand) {
            let job = Job(url: url)
            jobs.append(job)
            if selection == nil { selection = job.id }
            Task {
                do {
                    let info = try await FFmpeg.probe(url)
                    job.info = info
                    if info.audioTracks.isEmpty, job.state == .waiting {
                        job.state = .failed("No audio track found in this file.")
                    }
                } catch {
                    job.state = .failed(error.localizedDescription)
                }
            }
        }
    }

    private static func expand(_ url: URL) -> [URL] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return [] }
        guard isDirectory.boolValue else { return [url] }
        let contents = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return (contents?.allObjects as? [URL] ?? [])
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Choose audio or video files, or folders containing them"
        panel.allowedContentTypes = [.folder] + Self.extensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func remove(_ id: Job.ID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), !jobs[index].isRunning else { return }
        jobs.remove(at: index)
        if selection == id { selection = jobs.first?.id }
    }

    func applyToAll(from source: Job) {
        for job in jobs where job.id != source.id && !job.isRunning {
            let track = job.options.audioTrack
            job.options = source.options
            job.options.audioTrack = track
        }
    }

    func start() {
        guard canStart else { return }
        task = Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Separating stems")
            let worker = Worker()
            // Looked up on every iteration, so files added or reordered while running are respected.
            while !Task.isCancelled, let job = jobs.first(where: { $0.state == .waiting }) {
                await run(job, using: worker)
            }
            await worker.stop()
            ProcessInfo.processInfo.endActivity(activity)
            task = nil
        }
    }

    func stop() {
        task?.cancel()
    }

    private func run(_ job: Job, using worker: Worker) async {
        let options = job.options
        let began = Date()
        let files = FileManager.default
        // On the destination volume, so the final move is a rename.
        let work = options.destination.appending(path: ".stemseparator-\(job.id.uuidString)")
        defer { try? files.removeItem(at: work) }

        do {
            if !models.isInstalled(options.preset.model) {
                let host = models.model(options.preset.model)?.files.first?.url.host ?? "the model server"
                let stage = "Downloading model from \(host)"
                job.state = .running(stage: stage, fraction: 0)
                try await models.install(options.preset.model) { fraction in
                    Task { @MainActor in
                        if job.isRunning { job.state = .running(stage: stage, fraction: fraction) }
                    }
                }
            }
            job.state = .running(stage: "Reading audio", fraction: 0)
            try files.createDirectory(at: work, withIntermediateDirectories: true)
            let decoded = work.appending(path: "input.wav")
            let channels = job.info.flatMap { options.audioTrack < $0.channelCounts.count ? $0.channelCounts[options.audioTrack] : nil }
            try await FFmpeg.decode(job.url, track: options.audioTrack, channels: channels, downmix: options.downmix, to: decoded)

            job.state = .running(stage: "Loading model", fraction: 0.03)
            let stems = try await worker.separate(
                input: decoded, into: work.appending(path: "raw"), options: options
            ) { fraction in
                await MainActor.run {
                    guard job.isRunning else { return }
                    job.state = .running(stage: "Separating", fraction: 0.03 + fraction * 0.90)
                }
            }

            let name = job.url.deletingPathExtension().lastPathComponent
            let result = work.appending(path: "result")
            try files.createDirectory(at: result, withIntermediateDirectories: true)
            // One scale for every stem, so their levels stay in proportion and still add up to the mix.
            let loudest = stems.map(\.peak).max() ?? 0
            for (index, stem) in stems.enumerated() {
                job.state = .running(stage: "Saving", fraction: 0.93 + 0.07 * Double(index) / Double(stems.count))
                let label = stem.name.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
                try await FFmpeg.encode(
                    URL(filePath: stem.path), peak: loudest, options: options,
                    to: result.appending(path: "\(name) - \(label).\(options.format.fileExtension)"))
            }

            try Task.checkCancellation()
            var folder = options.destination.appending(path: name)
            var counter = 2
            while files.fileExists(atPath: folder.path) {
                folder = options.destination.appending(path: "\(name) \(counter)")
                counter += 1
            }
            try files.moveItem(at: result, to: folder)
            job.state = .done(folder: folder, seconds: Int(Date().timeIntervalSince(began).rounded()))
        } catch {
            if Task.isCancelled || error is CancellationError {
                job.state = .waiting
            } else {
                job.state = .failed(error.localizedDescription)
            }
            // A failed or cancelled worker may be mid-job; the next file gets a fresh one.
            await worker.stop()
        }
    }
}
