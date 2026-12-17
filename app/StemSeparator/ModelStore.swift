// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

struct ModelManifest: Decodable, Sendable {
    struct File: Decodable, Sendable {
        var file: String
        var url: URL
        var sha256: String
        var bytes: Int64
    }
    struct Model: Decodable, Sendable {
        var description: String
        var files: [File]
        var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    }
    var models: [String: Model]

    static func load() -> ModelManifest {
        let data = try? Data(contentsOf: Toolchain.current.manifest)
        return data.flatMap { try? JSONDecoder().decode(ModelManifest.self, from: $0) } ?? ModelManifest(models: [:])
    }
}

/// Downloads and tracks the separation models.
@MainActor @Observable
final class ModelStore {
    let manifest = ModelManifest.load()
    private(set) var progress: [String: Double] = [:]
    private var revision = 0
    private var installs: [String: Task<Void, Error>] = [:]

    func model(_ name: String) -> ModelManifest.Model? { manifest.models[name] }

    func isInstalled(_ name: String) -> Bool {
        _ = revision  // makes views refresh after an install
        guard let model = model(name) else { return false }
        let directory = Toolchain.current.models
        return model.files.allSatisfy {
            FileManager.default.fileExists(atPath: directory.appending(path: $0.file).path)
        }
    }

    func isInstalling(_ name: String) -> Bool { installs[name] != nil }

    /// Only models in the app's own folder can be removed, never a shared cache used in development.
    var canRemove: Bool { Toolchain.current.devEnvironment == nil }

    func remove(_ name: String) throws {
        guard canRemove, !isInstalling(name), let model = model(name) else { return }
        for file in model.files {
            for suffix in ["", ".part"] {
                let url = Toolchain.current.models.appending(path: file.file + suffix)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
        }
        revision += 1
    }

    /// Installs a model if it is missing. Cancelling the caller stops the download but keeps the
    /// partial file, so the next attempt resumes.
    func install(_ name: String, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        guard let model = model(name) else { throw StemError("Unknown model “\(name)”.") }
        if isInstalled(name) { return }
        for file in model.files { try NetworkPolicy.check(file.url, for: .models) }
        let task: Task<Void, Error>
        if let running = installs[name] {
            task = running
        } else {
            let directory = Toolchain.current.models
            task = Task {
                try await Downloader.install(model.files, into: directory) { [weak self] fraction in
                    onProgress(fraction)
                    Task { @MainActor in self?.progress[name] = fraction }
                }
            }
            installs[name] = task
            progress[name] = 0
        }
        defer {
            if installs[name] == task { installs[name] = nil }
            progress[name] = nil
            revision += 1
        }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

enum Downloader {
    private enum Event {
        case response(status: Int)
        case data(Data)
    }

    /// Streams an HTTP response in chunks. Ending the stream cancels the request.
    private static func stream(_ request: URLRequest) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let delegate = ChunkDelegate(continuation)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            session.dataTask(with: request).resume()
            continuation.onTermination = { _ in session.invalidateAndCancel() }
        }
    }

    private final class ChunkDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let continuation: AsyncThrowingStream<Event, Error>.Continuation
        init(_ continuation: AsyncThrowingStream<Event, Error>.Continuation) { self.continuation = continuation }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            continuation.yield(.response(status: (response as? HTTPURLResponse)?.statusCode ?? 0))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            continuation.yield(.data(data))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            continuation.finish(throwing: error)
        }
    }

    static func install(
        _ files: [ModelManifest.File], into directory: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let total = Double(files.reduce(0) { $0 + $1.bytes })
        var finished: Int64 = 0
        for file in files {
            let base = finished
            try await download(file, into: directory) { received in
                progress((Double(base) + Double(received)) / total)
            }
            finished += file.bytes
        }
    }

    private static func download(
        _ file: ModelManifest.File, into directory: URL, progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let files = FileManager.default
        let destination = directory.appending(path: file.file)
        if files.fileExists(atPath: destination.path) { return }
        let partial = directory.appending(path: file.file + ".part")

        var offset = (try? files.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? 0
        if offset > file.bytes { offset = 0 }

        if offset < file.bytes {
            var request = URLRequest(url: file.url)
            if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
            if offset == 0 { files.createFile(atPath: partial.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: partial)
            defer { try? handle.close() }
            try handle.seekToEnd()

            var lastReport = Date.distantPast
            for try await event in stream(request) {
                switch event {
                case .response(let status):
                    if status == 200, offset > 0 {  // the server ignored the range: start over
                        try handle.truncate(atOffset: 0)
                        offset = 0
                    } else if status != 200, status != 206 {
                        throw StemError("The download server answered with error \(status).")
                    }
                case .data(let chunk):
                    try handle.write(contentsOf: chunk)
                    offset += Int64(chunk.count)
                    if Date().timeIntervalSince(lastReport) > 0.1 {
                        lastReport = Date()
                        progress(offset)
                    }
                }
            }
            try Task.checkCancellation()
        }

        progress(file.bytes)
        let digest = try await Task.detached { () -> String in
            let reader = try FileHandle(forReadingFrom: partial)
            defer { try? reader.close() }
            var hasher = SHA256()
            while let block = try reader.read(upToCount: 1 << 20), !block.isEmpty { hasher.update(data: block) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
        guard digest == file.sha256 else {
            try? files.removeItem(at: partial)
            throw StemError("The downloaded file \(file.file) is damaged. Please try again.")
        }
        try files.moveItem(at: partial, to: destination)
    }
}
