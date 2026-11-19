import SwiftUI

@main
struct SammyApp: App {
    var body: some Scene {
        Window("Sammy", id: "main") {
            ContentView()
                .capsuleControls()
                .frame(minWidth: 720, minHeight: 480)
        }
        .windowToolbarStyle(.unified)
    }
}
