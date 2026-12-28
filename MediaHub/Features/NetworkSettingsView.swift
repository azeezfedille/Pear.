import SwiftUI

/// One-tap switch between saved networks. Shows nothing until there is something to switch to.
struct NetworkPicker: View {
    var body: some View {
        let store = SavedNetworks.shared
        let detected = Connectivity.shared.detected
        if SavedNetworks.canChoose(detected), !store.networks.isEmpty {
            Picker("Switch network", systemImage: "arrow.left.arrow.right", selection: Binding(
                get: { store.network(for: Connectivity.shared.network.key)?.key },
                set: { store.choose($0, for: detected) })) {
                Text("Automatic").tag(String?.none)
                ForEach(store.networks) { n in
                    Label(n.name, systemImage: n.category.symbol).tag(Optional(n.key))
                }
            }
            .pickerStyle(.menu)
        }
    }
}

/// Settings -> Playback -> Networks: name your networks, sort them into categories, switch between them, and see what
/// is saved for each one.
struct NetworkSettingsView: View {
    @Environment(PinnedSources.self) private var pins
    @AppStorage(PerNetwork.key) private var perNetwork = true
    @AppStorage(QualityPrefs.storageKey) private var qualityRaw = ""
    @State private var draft: Draft?

    private struct Draft: Identifiable {
        let id = UUID()
        var key: String?
        var name = ""
        var category = NetworkCategory.home
    }

    private var store: SavedNetworks { .shared }
    private var current: NetworkIdentity { Connectivity.shared.network }
    private var detected: NetworkIdentity { Connectivity.shared.detected }

    /// Keys with a pin or quality filter that the user has not named.
    private var unnamedKeys: [String] {
        var keys = Set(pins.networksWithPins.map { $0.key })
        keys.formUnion(QualityPrefs.networkKeys(in: qualityRaw))
        return keys.filter { store.network(for: $0) == nil }.sorted()
    }

    private func title(for key: String) -> String {
        if key == current.key { return current.name }
        switch key {
        case "cellular": return "Cellular"
        case "hotspot": return "Personal Hotspot"
        case "wifi": return "Wi-Fi"
        case "wired": return "Ethernet"
        default:
            if key.hasPrefix("ssid:") { return String(key.dropFirst(5)) }
            if key.hasPrefix("wifi:") { return "Wi-Fi (\(key.dropFirst(5)))" }
            if key.hasPrefix("wired:") { return "Ethernet (\(key.dropFirst(6)))" }
            return "Network"
        }
    }

    private func detail(for key: String) -> String {
        var parts: [String] = []
        let pinned = pins.networksWithPins.first { $0.key == key }?.count ?? 0
        if pinned > 0 { parts.append("\(pinned) pinned source\(pinned == 1 ? "" : "s")") }
        if QualityPrefs.networkKeys(in: qualityRaw).contains(key) { parts.append("quality filter") }
        return parts.isEmpty ? "Nothing saved yet" : parts.joined(separator: " · ")
    }

    var body: some View {
        Form {
            Section {
                Toggle("Remember per network", isOn: $perNetwork)
                LabeledContent("You're on", value: current.name)
                NetworkPicker()
                Button(SavedNetworks.canChoose(detected) ? "Add a network for this connection" : "Name this connection",
                       systemImage: "plus") {
                    draft = Draft(key: SavedNetworks.canChoose(detected) ? nil : detected.key)
                }
                .disabled(detected.kind == .other)
            } footer: {
                Text("Pinned sources and the quality filter are saved for the network you're on. Your pick is remembered for this connection until you change it, here or in the Quality filter.")
            }

            #if os(iOS)
            if !detected.key.hasPrefix("ssid:") {
                Section("Why can't Pear. see my Wi-Fi name?") {
                    Text("This is an iOS restriction, not a bug in Pear. iOS only shares the Wi-Fi name with apps that have a special Apple permission, which apps run through LiveContainer or sideloaded with a free Apple ID don't get. It also hides the router's MAC address. All Pear. can see is the router's local address, which many networks share (such as 192.168.1.1). So name your networks here, and switch if Pear. has the wrong one.")
                        .font(.archivo(.footnote)).foregroundStyle(.secondary)
                }
            }
            #endif

            ForEach(NetworkCategory.allCases) { category in
                let list = store.networks.filter { $0.category == category }
                if !list.isEmpty {
                    Section(category.title) {
                        ForEach(list) { n in
                            row(n.key, name: n.name, symbol: category.symbol)
                                .swipeActions {
                                    Button("Forget", role: .destructive) { forget(n.key) }
                                    Button("Edit") { draft = Draft(key: n.key, name: n.name, category: n.category) }
                                        .tint(.orange)
                                }
                        }
                    }
                }
            }

            if !unnamedKeys.isEmpty {
                Section("Not named yet") {
                    ForEach(unnamedKeys, id: \.self) { key in
                        row(key, name: title(for: key), symbol: "questionmark.circle")
                            .swipeActions {
                                Button("Forget", role: .destructive) { forget(key) }
                                Button("Name") { draft = Draft(key: key) }.tint(.orange)
                            }
                    }
                }
            }
        }
        .navigationTitle("Networks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $draft) { _ in editor }
    }

    /// Tapping a saved network switches to it.
    private func row(_ key: String, name: String, symbol: String) -> some View {
        Button {
            if store.network(for: key) != nil { store.choose(key, for: detected) }
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        Text(detail(for: key)).font(.archivo(.caption)).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: symbol) }
                Spacer()
                if key == current.key { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var editor: some View {
        let name = Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 })
        let category = Binding(get: { draft?.category ?? .home }, set: { draft?.category = $0 })
        return NavigationStack {
            Form {
                TextField("Name, such as Home or Office", text: name)
                Picker("Category", selection: category) {
                    ForEach(NetworkCategory.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            }
            .navigationTitle("Network")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { draft = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let d = draft {
                            store.save(key: d.key, name: d.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                       category: d.category, detected: detected)
                        }
                        draft = nil
                    }
                    .disabled(name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func forget(_ key: String) {
        store.remove(key)
        pins.clearPins(forNetwork: key)
        qualityRaw = QualityPrefs.clearing(qualityRaw, networkKey: key)
    }
}
