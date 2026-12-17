// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

extension Process {
    /// Starts the process and returns its exit status once it has exited.
    ///
    /// This deliberately avoids `waitUntilExit()`: called from a background thread it can fail to
    /// return after the process has already exited (seen in practice, about once per hundred runs),
    /// which froze the queue. The termination handler is reliable.
    func runUntilExit() async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try run()
                if Task.isCancelled { terminate() }
            } catch {
                terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
