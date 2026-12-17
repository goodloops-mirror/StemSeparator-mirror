// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Installs Python, the libraries and the default model on first launch.
@MainActor @Observable
final class SetupManager {
    enum Step: Int, CaseIterable {
        case python, libraries, model, check

        var title: String {
            switch self {
            case .python: "Python"
            case .libraries: "Machine learning libraries"
            case .model: "Separation model"
            case .check: "Test run"
            }
        }
    }

    enum Status { case pending, running, done, failed }
    enum Phase: Equatable { case ready, needed, running, failed(String) }

    static let defaultModel = "htdemucs_6s"
    static let pythonVersion = "3.12"
    static let requiredFreeBytes: Int64 = 2_000_000_000

    private struct Record: Codable {
        var lockfile: String
        var device: String
    }

    private(set) var phase: Phase
    private(set) var statuses: [Step: Status] = [:]
    private(set) var detail = ""
    private(set) var modelFraction = 0.0
    private(set) var device: String?
    private var task: Task<Void, Never>?
    private let models: ModelStore

    init(models: ModelStore) {
        self.models = models
        phase = Self.isInstalled() ? .ready : .needed
    }

    nonisolated static func isInstalled() -> Bool {
        let tools = Toolchain.current
        if tools.devEnvironment != nil { return true }
        guard FileManager.default.isExecutableFile(atPath: tools.python.path),
              let data = try? Data(contentsOf: tools.setupRecord),
              let record = try? JSONDecoder().decode(Record.self, from: data)
        else { return false }
        return record.lockfile == tools.lockfileHash
    }

    var freeSpace: Int64 {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    var logURL: URL { Toolchain.logs.appending(path: "setup.log") }

    var canReset: Bool { phase != .running && Toolchain.current.devEnvironment == nil }

    /// Deletes Python and the libraries so the next launch sets them up again. Models are kept.
    func reset() throws {
        guard canReset else { return }
        let tools = Toolchain.current
        for url in [tools.pythonInstallDir, tools.venv, tools.uvCache, tools.setupRecord]
        where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        phase = .needed
        statuses = [:]
        device = nil
    }

    /// Starts the installation. The caller has to have the user's permission for all downloads.
    func start() {
        guard task == nil else { return }
        guard NetworkPolicy.allAllowed else {
            phase = .failed("Downloads are not allowed. Allow them in Settings → Network, or try again and choose “Allow and Set Up”.")
            return
        }
        phase = .running
        statuses = [:]
        detail = ""
        task = Task {
            do {
                try await perform()
                phase = .ready
            } catch {
                if Task.isCancelled || error is CancellationError {
                    phase = .needed
                } else {
                    phase = .failed(error.localizedDescription)
                }
                if let step = statuses.first(where: { $0.value == .running })?.key { statuses[step] = .failed }
            }
            task = nil
        }
    }

    func cancel() { task?.cancel() }

    private func uv(_ arguments: [String], log: FileHandle?) async throws {
        let tools = Toolchain.current
        let environment = tools.processEnvironment([
            "UV_PYTHON_INSTALL_DIR": tools.pythonInstallDir.path,
            "UV_CACHE_DIR": tools.uvCache.path,
            "UV_NO_CONFIG": "1",
            "UV_PYTHON_PREFERENCE": "only-managed",
            "UV_NO_PROGRESS": "1",
            "UV_PYTHON_INSTALL_BIN": "0",
            "NO_COLOR": "1",
        ])
        try await Subprocess.run(tools.uv, arguments, environment: environment, log: log) { line in
            // uv's closing hint about activating the environment means nothing to the user.
            guard !line.hasPrefix("Activate with") else { return }
            Task { @MainActor in self.detail = line }
        }
    }

    private func perform() async throws {
        let tools = Toolchain.current
        let files = FileManager.default
        guard files.isExecutableFile(atPath: tools.uv.path) else {
            throw StemError("This copy of the app is incomplete: the installer tool is missing.")
        }
        guard freeSpace > Self.requiredFreeBytes else {
            throw StemError("There is not enough free disk space. About 2 GB are needed.")
        }
        try files.createDirectory(at: tools.support, withIntermediateDirectories: true)
        try files.createDirectory(at: Toolchain.logs, withIntermediateDirectories: true)
        files.createFile(atPath: logURL.path, contents: nil)
        let log = try FileHandle(forWritingTo: logURL)
        defer { try? log.close() }

        // A changed dependency set (after an app update) is installed into a fresh environment.
        try? files.removeItem(at: tools.setupRecord)

        statuses[.python] = .running
        detail = "Downloading Python…"
        // --no-bin: do not put a "python3.12" link into ~/.local/bin, everything stays in our folder.
        try await uv(["python", "install", Self.pythonVersion, "--no-bin"], log: log)
        statuses[.python] = .done

        statuses[.libraries] = .running
        detail = "Downloading libraries…"
        try await uv(["venv", tools.venv.path, "--python", Self.pythonVersion, "--clear"], log: log)
        try await uv([
            "pip", "install", "--python", tools.venv.appending(path: "bin/python").path,
            "--require-hashes", "--no-deps", "-r", tools.lockfile.path,
        ], log: log)
        statuses[.libraries] = .done

        statuses[.model] = .running
        detail = "Downloading the model…"
        modelFraction = 0
        try await models.install(Self.defaultModel) { fraction in
            Task { @MainActor in self.modelFraction = fraction }
        }
        statuses[.model] = .done

        statuses[.check] = .running
        detail = "Separating a short test clip…"
        var used = "mps"
        do {
            let worker = Worker()
            do {
                used = try await worker.selfTest(model: Self.defaultModel, device: "auto")
            } catch {
                await worker.stop()
                throw error
            }
            await worker.stop()
        } catch {
            if Task.isCancelled || error is CancellationError { throw error }
            // A GPU problem can kill the worker outright. Try again without the GPU.
            detail = "The GPU did not work, trying the CPU (slower)…"
            try? log.write(contentsOf: Data("GPU self-test failed: \(error.localizedDescription). Retrying on CPU.\n".utf8))
            let worker = Worker()
            do {
                used = try await worker.selfTest(model: Self.defaultModel, device: "cpu")
            } catch {
                await worker.stop()
                throw error
            }
            await worker.stop()
        }
        device = used
        statuses[.check] = .done

        let record = Record(lockfile: tools.lockfileHash, device: used)
        try JSONEncoder().encode(record).write(to: tools.setupRecord)
        try? files.removeItem(at: tools.uvCache)
        detail = ""
    }
}
