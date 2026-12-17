// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            DefaultsSettings().tabItem { Label("Defaults", systemImage: "slider.horizontal.3") }
            ModelSettings().tabItem { Label("Models", systemImage: "square.stack.3d.up") }
        }
        .frame(width: 480)
    }
}

private struct DefaultsSettings: View {
    @AppStorage(DefaultsKey.preset) private var preset = Preset.music6
    @AppStorage(DefaultsKey.format) private var format = OutputFormat.wav24
    @AppStorage(DefaultsKey.sampleRate) private var sampleRate = 44100
    @AppStorage(DefaultsKey.destination) private var destination = DefaultsKey.defaultDestination

    var body: some View {
        Form {
            Section("Defaults for new files") {
                PresetPicker(selection: $preset)
                FormatPicker(format: $format, sampleRate: $sampleRate)
                LabeledContent("Save to") {
                    FolderButton(url: Binding(
                        get: { URL(filePath: destination, directoryHint: .isDirectory) },
                        set: { destination = $0.path }))
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ModelSettings: View {
    @Environment(ModelStore.self) private var models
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
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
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
