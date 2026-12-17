// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

@main
struct StemSeparatorApp: App {
    @State private var models: ModelStore
    @State private var setup: SetupManager
    @State private var queue: QueueStore

    init() {
        let models = ModelStore()
        _models = State(initialValue: models)
        _setup = State(initialValue: SetupManager(models: models))
        _queue = State(initialValue: QueueStore(models: models))
    }

    var body: some Scene {
        Window("Stem Separator", id: "main") {
            RootView()
                .environment(queue)
                .environment(models)
                .environment(setup)
                .frame(minWidth: 780, minHeight: 420)
        }
        .defaultSize(width: 920, height: 660)
        Settings {
            SettingsView()
                .environment(models)
                .environment(setup)
                .environment(queue)
        }
    }
}
