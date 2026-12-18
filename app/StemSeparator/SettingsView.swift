// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            DefaultsSettings().tabItem { Label("Defaults", systemImage: "slider.horizontal.3") }
            ModelSettings().tabItem { Label("Models", systemImage: "square.stack.3d.up") }
            StorageSettings().tabItem { Label("Storage", systemImage: "internaldrive") }
            NetworkSettings().tabItem { Label("Network", systemImage: "network") }
        }
        .frame(width: 480)
    }
}

private struct DefaultsSettings: View {
    @AppStorage(DefaultsKey.preset) private var preset = Preset.music6
    @AppStorage(DefaultsKey.format) private var format = OutputFormat.wav24
    @AppStorage(DefaultsKey.sampleRate) private var sampleRate = 44100
    @AppStorage(DefaultsKey.destination) private var destination = ""
    @AppStorage(DefaultsKey.notify) private var notify = true

    var body: some View {
        Form {
            Section("Defaults for new files") {
                PresetPicker(selection: $preset)
                FormatPicker(format: $format, sampleRate: $sampleRate)
                LabeledContent("Save to") {
                    FolderButton(url: Binding(
                        get: { destination.isEmpty ? nil : URL(filePath: destination, directoryHint: .isDirectory) },
                        set: { destination = $0?.path ?? "" }))
                }
            }
            Section {
                Toggle("Notify me when the queue finishes", isOn: $notify)
            } footer: {
                Text("Only when Stem Separator is in the background. macOS asks for permission the first time.")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ModelSettings: View {
    @Environment(ModelStore.self) private var models
    @Environment(QueueStore.self) private var queue
    @State private var errors: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                ForEach(models.manifest.models.keys.sorted(), id: \.self) { name in
                    if let model = models.model(name) {
                        row(name, model)
                    }
                }
            } footer: {
                Text("Models are downloaded from Meta's public servers and kept in the app's folder. They are also downloaded automatically when a queued file needs one.")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ name: String, _ model: ModelManifest.Model) -> some View {
        LabeledContent {
            if models.isInstalled(name) {
                HStack {
                    Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    if models.canRemove {
                        Button("Remove") {
                            do { try models.remove(name) } catch { errors[name] = error.localizedDescription }
                        }
                        .disabled(queue.isRunning)
                        .help(queue.isRunning ? "Not while the queue is running" : "Delete this model to free disk space. It is downloaded again when needed.")
                    }
                }
            } else if let fraction = models.progress[name] {
                ProgressView(value: fraction).frame(width: 90)
            } else {
                Button("Download") {
                    errors[name] = nil
                    Task {
                        do { try await models.install(name) } catch {
                            errors[name] = error.localizedDescription
                        }
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.monospaced())
                Text("\(model.description) · \(ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file))")
                    .font(.caption).foregroundStyle(.secondary)
                if let error = errors[name] { Text(error).font(.caption).foregroundStyle(.red) }
            }
        }
    }
}

private struct NetworkSettings: View {
    var body: some View {
        Form {
            ForEach(NetworkGroup.ID.allCases, id: \.self) { id in
                NetworkToggle(group: NetworkPolicy.group(id))
            }
            Section {
                Text("These are all the servers Stem Separator can connect to. Your audio files and your results never leave your Mac, and the app sends no usage data. Like any download, these servers can see your IP address.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NetworkToggle: View {
    let group: NetworkGroup
    @AppStorage private var allowed: Bool

    init(group: NetworkGroup) {
        self.group = group
        _allowed = AppStorage(wrappedValue: false, NetworkPolicy.defaultsKey(group.id))
    }

    var body: some View {
        Section {
            Toggle(isOn: $allowed) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(group.title) (\(group.size))")
                    Text(group.purpose).font(.caption).foregroundStyle(.secondary)
                    Text(group.hosts.joined(separator: ", ")).font(.caption.monospaced())
                    if !group.fallbackHosts.isEmpty {
                        Text("if that fails: " + group.fallbackHosts.joined(separator: ", "))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(group.note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct StorageSettings: View {
    @Environment(SetupManager.self) private var setup
    @Environment(QueueStore.self) private var queue
    @State private var usage: StorageUsage?
    @State private var confirmReset = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("Disk space used") {
                row("Python and libraries", usage?.engine)
                row("Models", usage?.models)
                row("Logs", usage?.logs)
            }
            Section {
                Button("Show App Data in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Toolchain.current.support])
                }
                Button("Show Logs in Finder") {
                    try? FileManager.default.createDirectory(at: Toolchain.logs, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Toolchain.logs)
                }
            }
            Section {
                Button("Reset Environment…", role: .destructive) { confirmReset = true }
                    .disabled(!setup.canReset || queue.isRunning)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            } footer: {
                Text(Toolchain.current.devEnvironment != nil
                     ? "Not available while running with the development environment."
                     : "Deletes Python and the libraries so they are installed again from scratch. Models and your queue are kept. Use this if the app stops working after an update or a failed setup.")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task { usage = await Task.detached { StorageUsage.measure() }.value }
        .confirmationDialog("Reset the environment?", isPresented: $confirmReset) {
            Button("Delete and Set Up Again", role: .destructive) {
                do { try setup.reset(); error = nil } catch { self.error = error.localizedDescription }
                Task { usage = await Task.detached { StorageUsage.measure() }.value }
            }
        } message: {
            Text("Python and the libraries (about 1 GB) are deleted. The next setup downloads about 120 MB again. Your models, files and results are not touched.")
        }
    }

    private func row(_ title: String, _ bytes: Int64?) -> some View {
        LabeledContent(title) {
            if let bytes { Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).monospacedDigit() }
            else { ProgressView().controlSize(.small) }
        }
    }
}
