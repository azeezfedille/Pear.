import SwiftUI

/// Settings -> Playback -> Networks: which network you are on, whether sources are remembered per network, and what
/// has been saved for each one.
struct NetworkSettingsView: View {
    @Environment(PinnedSources.self) private var pins
    @AppStorage(PerNetwork.key) private var perNetwork = true
    @AppStorage(QualityPrefs.storageKey) private var qualityRaw = ""
    @AppStorage(NetworkNames.storageKey) private var namesRaw = ""     // only read so the list refreshes after a rename
    @State private var renaming: String?
    @State private var draftName = ""

    private var current: NetworkIdentity { Connectivity.shared.network }

    /// Every network that has a pinned source or a quality filter saved.
    private var savedKeys: [String] {
        var keys = Set(pins.networksWithPins.map { $0.key })
        keys.formUnion(QualityPrefs.networkKeys(in: qualityRaw))
        return keys.sorted { title(for: $0).localizedCaseInsensitiveCompare(title(for: $1)) == .orderedAscending }
    }

    private func title(for key: String) -> String {
        _ = namesRaw
        if let custom = NetworkNames.name(forKey: key) { return custom }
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
            return key
        }
    }

    private func detail(for key: String) -> String {
        var parts: [String] = []
        let pinned = pins.networksWithPins.first { $0.key == key }?.count ?? 0
        if pinned > 0 { parts.append("\(pinned) pinned source\(pinned == 1 ? "" : "s")") }
        if QualityPrefs.networkKeys(in: qualityRaw).contains(key) { parts.append("quality filter") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Form {
            Section {
                Toggle("Remember per network", isOn: $perNetwork)
                HStack {
                    Label("Current network", systemImage: "wifi")
                    Spacer()
                    Text(NetworkNames.name(for: current)).font(.archivo(.footnote)).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Pinned sources and the quality filter are saved for the network you are on, so a phone hotspot can use a lighter source than your home Wi-Fi. A pin you made before, or while this is off, still applies wherever a network has none of its own. Wi-Fi names need the system's permission, which sideloaded builds don't get; those networks are told apart by their router's address instead, and you can rename them here.")
            }

            if perNetwork {
                Section {
                    if savedKeys.isEmpty {
                        Text("Nothing saved yet. Pin a source or pick a quality filter while on a network and it shows up here.")
                            .font(.archivo(.footnote)).foregroundStyle(.secondary)
                    }
                    ForEach(savedKeys, id: \.self) { key in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(title(for: key)).font(.archivo(.body, weight: .semibold))
                                if key == current.key {
                                    Text("now").font(.archivo(.caption, weight: .bold)).foregroundStyle(.tint)
                                }
                            }
                            Text(detail(for: key)).font(.archivo(.caption)).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { forget(key) }
                            Button("Rename") { draftName = NetworkNames.name(forKey: key) ?? ""; renaming = key }
                                .tint(.orange)
                        }
                    }
                } header: {
                    Text("Saved networks")
                } footer: {
                    if !savedKeys.isEmpty { Text("Swipe a network to rename it or forget what is saved for it.") }
                }

                Section {
                    Button("Rename the current network") {
                        draftName = NetworkNames.name(forKey: current.key) ?? ""
                        renaming = current.key
                    }
                    .disabled(current.kind == .other)
                    Button("Forget everything saved per network", role: .destructive) {
                        pins.clearAllNetworkPins()
                        for key in QualityPrefs.networkKeys(in: qualityRaw) {
                            qualityRaw = QualityPrefs.clearing(qualityRaw, networkKey: key)
                        }
                    }
                    .disabled(savedKeys.isEmpty)
                }
            }
        }
        .navigationTitle("Networks")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Rename network", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $draftName)
            Button("Save") {
                if let key = renaming { NetworkNames.set(draftName, forKey: key) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Leave it empty to use the automatic name.")
        }
    }

    private func forget(_ key: String) {
        pins.clearPins(forNetwork: key)
        qualityRaw = QualityPrefs.clearing(qualityRaw, networkKey: key)
    }
}
