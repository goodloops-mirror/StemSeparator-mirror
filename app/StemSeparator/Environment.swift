// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

/// Where the external pieces live.
///
/// Everything the app installs goes under one folder, `~/Library/Application Support/StemSeparator`
/// (overridable with `STEM_SUPPORT_DIR`, which the tests use). Deleting that folder is a full uninstall.
///
/// Debug builds can instead use the repository's venv, Homebrew's ffmpeg and demucs-infer's model cache
/// by setting `STEM_DEV_ENV=1` in the Xcode scheme.
struct Toolchain: Sendable {
    var support: URL
    var resources: URL
    var devEnvironment: URL?  // repository root, only in dev mode

    var uv: URL { resources.appending(path: "uv") }
    var workerFolder: URL { resources.appending(path: "worker") }
    var worker: URL { workerFolder.appending(path: "stem_worker.py") }
    var lockfile: URL { workerFolder.appending(path: "requirements.lock") }
    var manifest: URL { workerFolder.appending(path: "models.json") }

    var pythonInstallDir: URL { support.appending(path: "python") }
    var uvCache: URL { support.appending(path: "cache") }
    var venv: URL { support.appending(path: "venv") }
    var setupRecord: URL { support.appending(path: "setup.json") }
    var queueFile: URL { support.appending(path: "queue.json") }

    var python: URL {
        devEnvironment.map { $0.appending(path: "venv/bin/python") } ?? venv.appending(path: "bin/python")
    }

    var models: URL {
        devEnvironment == nil
            ? support.appending(path: "models")
            : URL.homeDirectory.appending(path: ".cache/demucs-infer")
    }

    var ffmpeg: URL {
        let bundled = resources.appending(path: "ffmpeg")
        #if DEBUG
        if !FileManager.default.isExecutableFile(atPath: bundled.path) {
            return URL(filePath: "/opt/homebrew/bin/ffmpeg")
        }
        #endif
        return bundled
    }

    static let logs = URL.libraryDirectory.appending(path: "Logs/StemSeparator")

    static let current: Toolchain = {
        let environment = ProcessInfo.processInfo.environment
        let support = environment["STEM_SUPPORT_DIR"].map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.applicationSupportDirectory.appending(path: "StemSeparator")
        var dev: URL?
        #if DEBUG
        if environment["STEM_DEV_ENV"] == "1" {
            dev = URL(filePath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        }
        #endif
        return Toolchain(support: support, resources: Bundle.main.resourceURL!, devEnvironment: dev)
    }()

    /// Environment for Python and uv processes: nothing from the user's own shell may leak in.
    func processEnvironment(_ extra: [String: String] = [:]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in ["PYTHONPATH", "PYTHONHOME", "VIRTUAL_ENV", "CONDA_PREFIX", "UV_PYTHON", "PIP_REQUIRE_VIRTUALENV"] {
            environment[key] = nil
        }
        // Xcode (and other debuggers) inject DYLD_*, Metal validation and malloc debugging variables.
        // Passed on, they make PyTorch's GPU code abort, so child processes never see them.
        for key in environment.keys where ["DYLD_", "MTL_", "METAL_", "Malloc", "__XPC_"].contains(where: key.hasPrefix) {
            environment[key] = nil
        }
        environment["PYTHONNOUSERSITE"] = "1"
        return environment.merging(extra) { $1 }
    }

    /// "auto" (the GPU when there is one), or "cpu" if the setup test found the GPU unusable.
    var preferredDevice: String {
        guard let data = try? Data(contentsOf: setupRecord),
              let record = try? JSONDecoder().decode([String: String].self, from: data)
        else { return "auto" }
        return record["device"] == "cpu" ? "cpu" : "auto"
    }

    /// Fingerprint of the dependency set the installed environment must match.
    var lockfileHash: String {
        guard let data = try? Data(contentsOf: lockfile) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
