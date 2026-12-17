// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct RootView: View {
    @Environment(SetupManager.self) private var setup

    var body: some View {
        if setup.phase == .ready {
            ContentView()
        } else {
            SetupView()
        }
    }
}

struct SetupView: View {
    @Environment(SetupManager.self) private var setup
    @Environment(ModelStore.self) private var models

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Set up Stem Separator").font(.title.bold())
            Text("""
                Separation runs entirely on your Mac. To do that, the app needs to download Python, \
                the machine learning libraries and a separation model. This happens once and needs an \
                internet connection. Everything is kept in the app's own folder, and nothing else on \
                your Mac is changed.
                """)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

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
        case .ready:
            EmptyView()
        case .needed:
            let enough = setup.freeSpace > SetupManager.requiredFreeBytes
            Button("Set Up") { setup.start() }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!enough)
            Text(enough
                 ? "About 500 MB to download, 1 GB of disk space once installed."
                 : "Not enough free disk space. About 2 GB are needed.")
                .font(.caption).foregroundStyle(enough ? Color.secondary : Color.red)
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
