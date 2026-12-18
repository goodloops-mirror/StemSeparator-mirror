// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct RootView: View {
    @Environment(SetupManager.self) private var setup
    @AppStorage(DefaultsKey.destination) private var destination = ""

    var body: some View {
        if setup.phase != .ready {
            SetupView()
        } else if destination.isEmpty {
            ChooseFolderView()
        } else {
            ContentView()
        }
    }
}

/// The required choice of where results go. There is deliberately no default.
struct OutputFolderChoice: View {
    @Environment(QueueStore.self) private var queue
    @AppStorage(DefaultsKey.destination) private var destination = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Where should your stems be saved?").font(.headline)
            Text("Choose a folder. Stem Separator creates one subfolder per file in it, plus a hidden temporary folder while it is working. You can change this later, for every file or in Settings.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                FolderButton(url: Binding(
                    get: { destination.isEmpty ? nil : URL(filePath: destination, directoryHint: .isDirectory) },
                    set: { destination = $0?.path ?? "" }
                ), onChoose: { queue.useDestination($0) })
                if !destination.isEmpty {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .controlSize(.large)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// For a Mac that is already set up but has no chosen folder yet.
/// The choice takes effect through `RootView`, which then shows the queue.
struct ChooseFolderView: View {
    @Environment(QueueStore.self) private var queue
    @AppStorage(DefaultsKey.destination) private var destination = ""

    var body: some View {
        VStack(spacing: 20) {
            AppIconImage(size: 84)
            Text("One more thing").font(.title.bold())
            OutputFolderChoice()
        }
        .padding(32)
        .frame(maxWidth: 520, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }
}

struct SetupView: View {
    @Environment(SetupManager.self) private var setup
    @State private var declined = false

    var body: some View {
        if setup.phase == .needed {
            ConsentView(declined: $declined)
        } else {
            ProgressSetupView()
        }
    }
}

/// Shown before anything is downloaded: what the app will contact, what it will write, and a yes / no.
struct ConsentView: View {
    @Environment(SetupManager.self) private var setup
    @Binding var declined: Bool
    @AppStorage(DefaultsKey.destination) private var destination = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView { content.padding(32).frame(maxWidth: 600).frame(maxWidth: .infinity) }
            Divider()
            // Outside the scroll view, so the choice is on screen whatever the window size.
            VStack(spacing: 12) {
                if !declined { OutputFolderChoice() }
                buttons
            }
            .padding(16).frame(maxWidth: 600).frame(maxWidth: .infinity)
        }
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 10) {
                    AppIconImage(size: 84)
                    Text("Set up Stem Separator").font(.title.bold())
                    Text("Stem Separator works entirely on your Mac: your audio files are never uploaded. To get started it has to download three things. Here is exactly what it will connect to.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                ForEach(NetworkPolicy.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(group.title).font(.headline)
                            Spacer()
                            Text(group.size).foregroundStyle(.secondary)
                        }
                        Text(group.purpose).font(.callout).foregroundStyle(.secondary)
                        ForEach(group.hosts, id: \.self) { Text($0).font(.callout.monospaced()) }
                        if !group.fallbackHosts.isEmpty {
                            Text("if that fails: " + group.fallbackHosts.joined(separator: ", "))
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Like any download, these servers can see your IP address. The app itself has no account, analytics or tracking, and sends them nothing else.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("ffmpeg, which converts audio files, is already included in the app, so nothing is downloaded for it. It is built without any network support.")
                    .font(.caption).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("What else gets written to your Mac").font(.headline)
                    path("~/Library/Application Support/StemSeparator", "about 1 GB: Python, libraries, models and your queue. Delete this folder to uninstall.")
                    path("~/Library/Logs/StemSeparator", "plain text logs of setup and separation, so you can see what happened.")
                    path("App preferences", "the defaults you choose in Settings, and your answer here.")
                    Text("Nothing is installed anywhere else, and no system settings are changed.")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                }

                if declined {
                    Text("Without these downloads Stem Separator cannot separate anything. You can quit now and come back whenever you like. Nothing has been downloaded or changed.")
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                }
            }
    }

    private var buttons: some View {
                let enough = setup.freeSpace > SetupManager.requiredFreeBytes
                return HStack {
                    if declined {
                        Button("Quit") { NSApp.terminate(nil) }
                        Button("Review Again") { declined = false }
                    } else {
                        Button("Don't Allow") { declined = true }
                        Button("Allow and Set Up") {
                            NetworkPolicy.allowAll()
                            setup.start()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!enough || destination.isEmpty)
                        .keyboardShortcut(.defaultAction)
                    }
                    Spacer()
                    if destination.isEmpty, !declined {
                        Text("Choose an output folder to continue.").foregroundStyle(.secondary).font(.caption)
                    }
                    if !enough {
                        Text("Not enough free disk space. About 2 GB are needed.").foregroundStyle(.red).font(.caption)
                    }
                }
                .controlSize(.large)
    }

    private func path(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.callout.monospaced())
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ProgressSetupView: View {
    @Environment(SetupManager.self) private var setup

    var body: some View {
        VStack(spacing: 18) {
            AppIconImage(size: 84)
            Text("Setting up Stem Separator").font(.title.bold())

            VStack(alignment: .leading, spacing: 10) {
                ForEach(SetupManager.Step.allCases, id: \.self) { step in
                    HStack(spacing: 10) {
                        icon(for: setup.statuses[step] ?? .pending).frame(width: 20)
                        Text(step.title)
                        Spacer()
                        if step == .model, setup.statuses[step] == .running {
                            Text(setup.modelFraction, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: 380)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

            if setup.phase == .running {
                Text(setup.detail).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 420)
            }
            footer
        }
        .padding(32)
        .frame(maxWidth: 520, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var footer: some View {
        switch setup.phase {
        case .ready, .needed:
            EmptyView()
        case .running:
            Button("Cancel") { setup.cancel() }
        case .failed(let message):
            Text(message).foregroundStyle(.red).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Try Again") { setup.start() }.buttonStyle(.borderedProminent)
                Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([setup.logURL]) }
            }
        }
    }

    @ViewBuilder private func icon(for status: SetupManager.Status) -> some View {
        switch status {
        case .pending: Image(systemName: "circle").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}

/// The app's own icon, as the Dock shows it.
struct AppIconImage: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
