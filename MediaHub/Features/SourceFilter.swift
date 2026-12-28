import SwiftUI

/// Narrows a sources list to one add-on / provider. `id == nil` means "all add-ons".
enum SourceFilter {
    static func apply(_ groups: [(Addon, [StreamItem])], _ id: String?) -> [(Addon, [StreamItem])] {
        // A stale id (the add-on returned nothing this time) falls back to showing everything.
        guard let id, groups.contains(where: { $0.0.id == id }) else { return groups }
        return groups.filter { $0.0.id == id }
    }
}

/// Dropdown for choosing which add-on's sources to list. Shared by the details sheet and the player panel.
struct AddonFilterMenu: View {
    let groups: [(Addon, [StreamItem])]
    @Binding var selection: String?
    /// White-on-glass styling for the player; the default follows the system look.
    var onDark = false

    private var selectedName: String {
        guard let id = selection, let g = groups.first(where: { $0.0.id == id }) else { return "All add-ons" }
        return g.0.manifest.name
    }

    private func title(_ addon: Addon, _ items: [StreamItem]) -> String {
        let n = items.filter(\.isPlayable).count
        return n > 0 ? "\(addon.manifest.name) (\(n))" : addon.manifest.name
    }

    var body: some View {
        Menu {
            Picker("Add-on", selection: $selection) {
                Text("All add-ons").tag(String?.none)
                ForEach(groups, id: \.0.id) { addon, items in
                    Text(title(addon, items)).tag(String?.some(addon.id))
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(selectedName).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
            }
            .font(.archivo(.footnote, weight: .semibold))
            .foregroundStyle(onDark ? Color.white : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(onDark ? Color.white.opacity(0.14) : Color.secondary.opacity(0.18), in: Capsule())
            .frame(maxWidth: 190)
        }
    }
}

/// Dropdown for narrowing a sources list by picture quality (4K / 1080p / 720p / SD, HDR). Sits next to
/// `AddonFilterMenu` in the details sheet and the player panel. Only sizes that are in the list are offered.
struct QualityFilterMenu: View {
    let groups: [(Addon, [StreamItem])]
    @Binding var filter: QualityFilter
    /// Name of the network the choice is saved for, when it is saved per network.
    var networkName: String? = nil
    /// White-on-glass styling for the player; the default follows the system look.
    var onDark = false
    @State private var managingNetworks = false

    private var offered: [StreamResolution] {
        let present = Set(groups.flatMap { $0.1 }.map(\.resolution))
        return StreamResolution.allCases.filter { present.contains($0) || filter.resolutions.contains($0) }
    }

    private var label: String {
        let chosen = StreamResolution.allCases.filter { filter.resolutions.contains($0) }
        switch (chosen.count, filter.hdrOnly) {
        case (0, false): return "Quality"
        case (0, true): return "HDR"
        case (1, false): return chosen[0].title
        default: return "Quality · \(chosen.count + (filter.hdrOnly ? 1 : 0))"
        }
    }

    private func binding(_ r: StreamResolution) -> Binding<Bool> {
        Binding(get: { filter.resolutions.contains(r) },
                set: { on in
                    if on { filter.resolutions.insert(r) } else { filter.resolutions.remove(r) }
                })
    }

    var body: some View {
        Menu {
            Section {
                ForEach(offered) { r in
                    Toggle(r.title, isOn: binding(r))
                }
                Toggle("HDR / Dolby Vision", isOn: $filter.hdrOnly)
            } header: {
                if let networkName { Text("Saved for \(networkName)") }
            }
            if networkName != nil {
                NetworkPicker()
                // Not in the player: its panels can close under a sheet.
                if !onDark {
                    Button("Manage networks…", systemImage: "network") { managingNetworks = true }
                }
            }
            if filter.isActive {
                Button("Clear filter", systemImage: "xmark.circle", role: .destructive) { filter = QualityFilter() }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill"
                                                  : "line.3.horizontal.decrease.circle")
                    .font(.caption.weight(.bold))
                Text(label).lineLimit(1)
            }
            .font(.archivo(.footnote, weight: .semibold))
            .foregroundStyle(onDark ? Color.white : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(onDark ? Color.white.opacity(filter.isActive ? 0.28 : 0.14)
                               : Color.secondary.opacity(filter.isActive ? 0.32 : 0.18), in: Capsule())
            .frame(maxWidth: 160)
        }
        .sheet(isPresented: $managingNetworks) {
            NavigationStack {
                NetworkSettingsView()
                    .toolbar { Button("Done") { managingNetworks = false } }
            }
            .coversPages()
        }
    }
}
