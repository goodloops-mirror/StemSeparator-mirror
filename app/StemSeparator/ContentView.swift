// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct ContentView: View {
    @Environment(QueueStore.self) private var queue

    var body: some View {
        @Bindable var queue = queue
        VStack(spacing: 0) {
            HSplitView {
                list
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                Group {
                    if let job = queue.selectedJob {
                        JobInspector(job: job).id(job.id)
                    } else {
                        Text("No file selected").foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 320, idealWidth: 360, maxWidth: 460, maxHeight: .infinity)
            }
            Divider()
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .toolbar {
            Button("Add", systemImage: "plus") { queue.showOpenPanel() }
                .help("Add files or folders to the queue")
            Button("Start", systemImage: "play.fill") { queue.start() }
                .disabled(!queue.canStart)
                .help("Start separating the queued files")
            Button("Stop", systemImage: "stop.fill") { queue.stop() }
                .disabled(!queue.isRunning)
                .help("Stop the queue")
            Button("Clear Finished", systemImage: "checkmark.circle") { queue.clearFinished() }
                .disabled(!queue.hasFinished)
                .help("Remove finished files from the list. Their results stay where they are.")
        }
    }

    private var list: some View {
        @Bindable var queue = queue
        return List(selection: $queue.selection) {
            ForEach(queue.jobs) { job in
                JobRow(job: job)
                    .contextMenu {
                        if case .done(let folder, _) = job.state {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        }
                        if !job.isRunning, job.state != .waiting {
                            Button("Add to Queue Again") { job.state = .waiting }
                        }
                        Button("Remove", role: .destructive) { queue.remove(job.id) }
                            .disabled(job.isRunning)
                    }
            }
            .onMove { queue.jobs.move(fromOffsets: $0, toOffset: $1) }
        }
        .onDeleteCommand {
            if let id = queue.selection { queue.remove(id) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            queue.add(urls.filter(\.isFileURL))
            return true
        }
        .overlay {
            if queue.jobs.isEmpty {
                ContentUnavailableView(
                    "Drop files or folders here", systemImage: "waveform",
                    description: Text("Audio and video files are added to the queue."))
                .allowsHitTesting(false)
            }
        }
    }

    private var status: String {
        let jobs = queue.jobs
        if jobs.isEmpty { return "Queue is empty" }
        if let index = jobs.firstIndex(where: \.isRunning) { return "File \(index + 1) of \(jobs.count)" }
        let waiting = jobs.count { $0.state == .waiting }
        let failed = jobs.count { if case .failed = $0.state { true } else { false } }
        let done = jobs.count - waiting - failed
        return "\(waiting) waiting · \(done) done · \(failed) failed"
    }
}

struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            icon.frame(width: 18).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                detail.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var icon: some View {
        switch job.state {
        case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var detail: some View {
        switch job.state {
        case .waiting:
            Text("Waiting · \(job.options.preset.label)")
        case .running(let stage, let fraction):
            HStack {
                Text(stage)
                ProgressView(value: fraction)
                Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
        case .done(_, let seconds):
            Text("Done · \(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))")
        case .failed(let message):
            Text(message).lineLimit(3).help(message)
        }
    }
}
