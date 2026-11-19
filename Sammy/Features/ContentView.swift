import SwiftUI

/// The main window. For now it only says what's coming; the settings list replaces it.
struct ContentView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Sammy", systemImage: "switch.2")
        } description: {
            Text("Your Mac's settings, the obvious ones and the hidden ones, in one list.")
        }
    }
}

#Preview {
    ContentView()
}
