import SwiftUI

/// Settings › Network Watch: whether Sammy notes which servers apps talk to, how long it keeps
/// that, and what's recorded so far.
struct NetworkWatchTab: View {
    @Bindable var network: NetworkWatchModel
    @State private var clearing = false

    var body: some View {
        Form {
            Section {
                Toggle("Note which servers apps talk to", isOn: $network.isOn)
                Picker("Keep History For", selection: $network.historyDays) {
                    ForEach(NetworkWatchModel.dayChoices, id: \.self) { days in
                        Text(days == 1 ? String(localized: "1 Day") : String(localized: "\(days) Days")).tag(days)
                    }
                }
                .disabled(!network.isOn)
                Toggle("Leave out Apple's background processes", isOn: $network.ignoresAppleBackground)
                    .disabled(!network.isOn)
            } footer: {
                Text("About every 10 seconds while Sammy is open, it notes which internet servers each app is connected to and how much it sent and received. What It Does, in Applications, shows it for each app. The history stays on this Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                LabeledContent("Apps") {
                    Text(network.appCount, format: .number)
                        .rollingNumber(network.appCount)
                }
                LabeledContent("Servers") {
                    Text(network.serverCount, format: .number)
                        .rollingNumber(network.serverCount)
                }
                LabeledContent("Traffic") {
                    Text(Int64(clamping: network.totalBytes).formatted(.byteCount(style: .file)))
                        .rollingNumber(network.totalBytes)
                }
                if let oldest = network.oldestDay {
                    LabeledContent("Since") {
                        Text(oldest, format: .dateTime.weekday(.wide).month().day())
                    }
                }
                LabeledContent("") {
                    Button("Clear History…") { clearing = true }
                        .buttonStyle(.glass)
                        .disabled(network.records.isEmpty)
                }
            } header: {
                Text("Recorded")
            } footer: {
                Text("Sammy sees which servers an app talks to and how much, not what it sends: reading that needs a network filter, which Apple allows only for paid Developer ID apps. Traffic on your local network isn't noted.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear the Network History?", isPresented: $clearing) {
            Button("Clear History", role: .destructive) { network.clear() }
        } message: {
            Text("What Sammy noted about each app's servers is forgotten. Sammy keeps noting new traffic while Network Watch is on.")
        }
    }
}
