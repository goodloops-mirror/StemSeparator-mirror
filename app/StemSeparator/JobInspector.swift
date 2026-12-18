// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct JobInspector: View {
    @Environment(QueueStore.self) private var queue
    @Bindable var job: Job
    @State private var showAdvanced = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.url.lastPathComponent).font(.headline)
                    if let duration = job.info?.duration {
                        Text(duration).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if case .failed(let message) = job.state {
                Section("Problem") {
                    Text(message).textSelection(.enabled)
                    HStack {
                        Button("Try Again") { job.state = .waiting }
                        Button("Show Logs") {
                            try? FileManager.default.createDirectory(at: Toolchain.logs, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(Toolchain.logs)
                        }
                    }
                }
            }
            Section {
                PresetPicker(selection: $job.options.preset)
                if let tracks = job.info?.audioTracks, !tracks.isEmpty {
                    Picker("Audio track", selection: $job.options.audioTrack) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                }
            }
            if let counts = job.info?.channelCounts, job.options.audioTrack < counts.count,
               let channels = counts[job.options.audioTrack], channels > 2 {
                Section {
                    Picker("Surround downmix", selection: $job.options.downmix) {
                        ForEach(Downmix.allCases) { Text($0.title).tag($0) }
                    }
                    Text(job.options.downmix.explanation).font(.callout).foregroundStyle(.secondary)
                } footer: {
                    Text("The separation model works on stereo, so this track (\(channels) channels) is mixed down first.")
                }
            }
            Section("Output") {
                FormatPicker(format: $job.options.format, sampleRate: $job.options.sampleRate)
                LabeledContent("Save to") {
                    FolderButton(url: $job.options.destination)
                }
            }
            Section {
                DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                    Stepper("Shifts: \(job.options.shifts)", value: $job.options.shifts, in: 0...10)
                        .help("More shifts can improve quality slightly. Each one adds a full pass.")
                    LabeledContent("Overlap: \(job.options.overlap, format: .number.precision(.fractionLength(2)))") {
                        Slider(value: $job.options.overlap, in: 0.05...0.75, step: 0.05)
                    }
                }
            }
            Section {
                Button("Apply to All Files") { queue.applyToAll(from: job) }
                    .disabled(queue.jobs.count < 2)
            }
        }
        .formStyle(.grouped)
        .disabled(job.isRunning)
    }
}

struct PresetPicker: View {
    @Environment(ModelStore.self) private var models
    @Binding var selection: Preset

    var body: some View {
        Picker("Preset", selection: $selection) {
            ForEach(Preset.allCases) { preset in
                Text(preset.label).tag(preset)
            }
        }
        if let model = models.model(selection.model), !models.isInstalled(selection.model) {
            Text("Downloads \(ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)) the first time it is used.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct FormatPicker: View {
    @Binding var format: OutputFormat
    @Binding var sampleRate: Int

    var body: some View {
        Picker("Format", selection: $format) {
            ForEach(OutputFormat.allCases) { Text($0.label).tag($0) }
        }
        .onChange(of: format) {
            if !format.sampleRates.contains(sampleRate) { sampleRate = 48000 }
        }
        Picker("Sample rate", selection: $sampleRate) {
            ForEach(format.sampleRates, id: \.self) { rate in
                Text("\((Double(rate) / 1000).formatted()) kHz").tag(rate)
            }
        }
    }
}

struct FolderButton: View {
    @Binding var url: URL?
    var onChoose: (URL) -> Void = { _ in }

    var body: some View {
        Button {
            guard let chosen = Self.ask(startingAt: url) else { return }
            url = chosen
            onChoose(chosen)
        } label: {
            Text(url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Choose Folder…")
                .lineLimit(1).truncationMode(.middle)
        }
        .help(url?.path ?? "Choose where the separated files are saved")
    }

    /// Nothing is preselected for the user, and only a folder we can write to is accepted.
    @MainActor static func ask(startingAt url: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = url
        panel.message = "Choose the folder where your separated stems will be saved"
        panel.prompt = "Use This Folder"
        while panel.runModal() == .OK, let chosen = panel.url {
            if FileManager.default.isWritableFile(atPath: chosen.path) { return chosen }
            panel.message = "Stem Separator cannot write to that folder. Please choose another one."
        }
        return nil
    }
}
