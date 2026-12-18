// SPDX-License-Identifier: AGPL-3.0-or-later
import AppKit
import UniformTypeIdentifiers

@MainActor @Observable
final class QueueStore {
    var jobs: [Job] = []
    var selection: Job.ID?
    private var task: Task<Void, Never>?
    private let models: ModelStore

    init(models: ModelStore) {
        self.models = models
        restore()
        for name in [NSApplication.willTerminateNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.save() }
            }
        }
        let destinations = WorkFolders.rememberedDestinations + jobs.compactMap { $0.options.destination?.path }
        Task.detached(priority: .background) { WorkFolders.sweep(destinations) }
    }

    // MARK: Saving the queue

    func save() {
        guard let data = try? JSONEncoder().encode(jobs.map(SavedJob.init)) else { return }
        let file = Toolchain.current.queueFile
        // Don't create anything for an empty queue, for instance before the user has agreed to setup.
        guard !jobs.isEmpty || FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Toolchain.current.queueFile),
              let saved = try? JSONDecoder().decode([SavedJob].self, from: data) else { return }
        for entry in saved { insert(entry.makeJob()) }
    }

    /// Called when the user picks the output folder during onboarding: unfinished files go there too.
    func useDestination(_ folder: URL) {
        for job in jobs where !job.isRunning {
            if case .done = job.state { continue }
            job.options.destination = folder
        }
        if !jobs.isEmpty { save() }
    }

    func clearFinished() {
        jobs.removeAll { if case .done = $0.state { true } else { false } }
        if !jobs.contains(where: { $0.id == selection }) { selection = jobs.first?.id }
        save()
    }

    var hasFinished: Bool { jobs.contains { if case .done = $0.state { true } else { false } } }

    var isRunning: Bool { task != nil }
    var canStart: Bool { task == nil && jobs.contains { $0.state == .waiting } }
    var selectedJob: Job? { jobs.first { $0.id == selection } }

    static let extensions: Set<String> = [
        "wav", "flac", "mp3", "m4a", "aac", "aif", "aiff", "ogg", "opus", "wma", "caf",
        "mp4", "mkv", "mov", "avi", "m4v", "webm",
    ]

    func add(_ urls: [URL]) {
        for url in urls.flatMap(Self.expand) { insert(Job(url: url)) }
        save()
    }

    /// Puts a job in the list and reads its audio tracks in the background.
    private func insert(_ job: Job) {
        jobs.append(job)
        if selection == nil { selection = job.id }
        Task {
            guard FileManager.default.fileExists(atPath: job.url.path) else {
                if job.state == .waiting { job.state = .failed("The file is no longer at \(job.url.path).") }
                return
            }
            do {
                let info = try await FFmpeg.probe(job.url)
                job.info = info
                if info.audioTracks.isEmpty, job.state == .waiting {
                    job.state = .failed("No audio track found in this file.")
                }
            } catch {
                if job.state == .waiting { job.state = .failed(error.localizedDescription) }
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
        save()
    }

    func applyToAll(from source: Job) {
        for job in jobs where job.id != source.id && !job.isRunning {
            let track = job.options.audioTrack
            job.options = source.options
            job.options.audioTrack = track
        }
        save()
    }

    func start() {
        guard canStart else { return }
        Notifier.requestPermission()
        save()
        task = Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Separating stems")
            let worker = Worker()
            // Looked up on every iteration, so files added or reordered while running are respected.
            var succeeded = 0, failed = 0
            while !Task.isCancelled, let job = jobs.first(where: { $0.state == .waiting }) {
                await run(job, using: worker)
                switch job.state {
                case .done: succeeded += 1
                case .failed: failed += 1
                default: break
                }
                save()
            }
            if !Task.isCancelled { Notifier.queueFinished(succeeded: succeeded, failed: failed) }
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
        // The folder has to exist already: a missing one (an unplugged drive, say) is reported, not recreated.
        var isFolder: ObjCBool = false
        guard let destination = options.destination,
              files.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue else {
            job.state = .failed(options.destination.map { "The output folder \($0.path) is not available. Choose another one under “Save to”." }
                ?? "Choose an output folder under “Save to” first.")
            return
        }
        WorkFolders.remember(destination)
        // On the destination volume, so the final move is a rename.
        let work = destination.appending(path: ".stemseparator-\(job.id.uuidString)")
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
            try files.createDirectory(at: work, withIntermediateDirectories: false)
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
            var folder = destination.appending(path: name)
            var counter = 2
            while files.fileExists(atPath: folder.path) {
                folder = destination.appending(path: "\(name) \(counter)")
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
