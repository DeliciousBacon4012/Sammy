import SwiftUI

@main
struct SammyApp: App {
    init() {
        #if DEBUG
        // `-SammyDebugDumpReadings <path>` writes what every setting reads as, for checking the
        // reader against `defaults read`. It only reads.
        if let path = UserDefaults.standard.string(forKey: "SammyDebugDumpReadings") {
            Task.detached {
                let readings = await SettingsReader.live().readAll()
                let lines = Catalog.all.map { "\($0.id) = \(readings[$0.id].map { String(describing: $0) } ?? "missing")" }
                try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        #endif
    }

    var body: some Scene {
        Window("Sammy", id: "main") {
            SettingsWindow()
                .capsuleControls()
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1_100, height: 760)
        .windowToolbarStyle(.unified)
    }
}
