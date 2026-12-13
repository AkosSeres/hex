import SwiftUI

struct KeyboardConnectionCheck: View {
    @State private var request: String?
    @State private var input = ""

    var body: some View {
        Section("Installation") {
            LabeledContent("App", value: Bundle.main.bundleIdentifier ?? "Unknown")
            LabeledContent("Expected keyboard", value: KeyboardSetupMonitor.keyboardBundleID)
            LabeledContent("Group", value: KeyboardBridge.appGroup)
            let available = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup) != nil
            LabeledContent("App container", value: available ? "Shared" : "No shared container")
            LabeledContent("Parakeet storage", value: available ? "Shared" : "App only")
        }
        Section("Two-way settings check") {
            if let store = KeyboardBridge.sharedDefaults {
                Button("Start new check") { request = HexConnectionProbe.start(in: store) }
                if let request {
                    TextField("Tap here and switch to HEX HU", text: $input)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        VStack(alignment: .leading) {
                            Text(HexConnectionProbe.received(request, in: store) ? "Round trip confirmed" : "Waiting for HEX HU with Full Access")
                            if HexConnectionProbe.received(request, in: store) {
                                Text("Responder: \(store.string(forKey: HexConnectionProbe.responder) ?? "Unknown")")
                                Text(store.bool(forKey: HexConnectionProbe.container) ? "Keyboard container available" : "Keyboard container unavailable")
                            }
                            if let date = KeyboardBridge().fullAccessOnReport?.at {
                                Text("Last Full Access confirmation: \(Date(timeIntervalSince1970: date).formatted())")
                            }
                        }
                    }
                }
            } else { Text("Preferences unavailable") }
        }
    }
}
