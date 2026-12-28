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

/// Button for narrowing a sources list by picture quality, with its own small window of options that stays open while
/// several are picked. Sits next to `AddonFilterMenu` in the details sheet and the player panel.
struct QualityFilterButton: View {
    /// The sources the counts are taken from: what the add-on filter left.
    let groups: [(Addon, [StreamItem])]
    @Binding var filter: QualityFilter
    /// Name of the network the choice is saved for, when it is saved per network.
    var networkName: String? = nil
    /// White-on-glass styling for the player; the default follows the system look.
    var onDark = false
    @State private var open = false
    @State private var managingNetworks = false

    /// "4K, 1080p · HDR"; more than two sizes are counted instead of listed.
    private var label: String {
        let chosen = StreamResolution.allCases.filter { filter.resolutions.contains($0) }
        var parts: [String] = []
        if chosen.count > 2 { parts.append("\(chosen.count) sizes") }
        else if !chosen.isEmpty { parts.append(chosen.map(\.title).joined(separator: ", ")) }
        if filter.hdrOnly { parts.append("HDR") }
        return parts.isEmpty ? "Quality" : parts.joined(separator: " · ")
    }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.bold))
                Text(label).lineLimit(1)
            }
            .font(.archivo(.footnote, weight: .semibold))
            .foregroundStyle(onDark ? Color.white : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(onDark ? Color.white.opacity(filter.isActive ? 0.28 : 0.14)
                               : Color.secondary.opacity(filter.isActive ? 0.32 : 0.18), in: Capsule())
            .frame(maxWidth: 160)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Quality filter")
        .accessibilityValue(filter.isActive ? label : "Off")
        .popover(isPresented: $open) {
            QualityFilterPanel(groups: groups, filter: $filter, networkName: networkName,
                               // Not in the player: its panels can close under a sheet.
                               onManageNetworks: onDark ? nil : { manageNetworks() })
                // A small floating window on iPhone too, instead of a sheet.
                .presentationCompactAdaptation(.popover)
        }
        .sheet(isPresented: $managingNetworks) {
            NavigationStack {
                NetworkSettingsView()
                    .toolbar { Button("Done") { managingNetworks = false } }
            }
            .coversPages()
        }
    }

    /// The window has to be gone before the sheet can come up.
    private func manageNetworks() {
        open = false
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            managingNetworks = true
        }
    }
}

/// The window itself: sizes as small tiles with how many sources each has, an HDR switch, and the network it is saved for.
private struct QualityFilterPanel: View {
    let groups: [(Addon, [StreamItem])]
    @Binding var filter: QualityFilter
    let networkName: String?
    let onManageNetworks: (() -> Void)?

    @Environment(ThemeStore.self) private var theme

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    private var streams: [StreamItem] { groups.flatMap { $0.1 } }

    var body: some View {
        // Scrolls only when the window is too short for it (a phone held sideways with large text).
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(width: 280)
    }

    private var content: some View {
        let all = streams
        // Each tile counts what it would show with the HDR switch as it is now.
        let pool = filter.hdrOnly ? all.filter(\.isHDR) : all
        var counts: [StreamResolution: Int] = [:]
        for s in pool { counts[s.resolution, default: 0] += 1 }
        let present = Set(all.map(\.resolution))
        let offered = StreamResolution.allCases.filter { present.contains($0) || filter.resolutions.contains($0) }
        let hdrCount = all.filter { $0.isHDR && (filter.resolutions.isEmpty || filter.resolutions.contains($0.resolution)) }.count
        let shown = all.filter(filter.matches).count

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Quality").font(.archivo(.headline))
                    Text(filter.isActive ? "Showing \(shown) of \(all.count)" : "\(all.count) source\(all.count == 1 ? "" : "s")")
                        .font(.archivo(.caption)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button("Reset") { filter = QualityFilter() }
                    .font(.archivo(.footnote, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .opacity(filter.isActive ? 1 : 0)
                    .disabled(!filter.isActive)
            }

            LazyVGrid(columns: Self.columns, spacing: 6) {
                tile("All", count: pool.count, on: filter.resolutions.isEmpty) { filter.resolutions = [] }
                ForEach(offered) { r in
                    let on = filter.resolutions.contains(r)
                    tile(r == .unlabelled ? "Other" : r.title, count: counts[r, default: 0], on: on) {
                        if on { filter.resolutions.remove(r) } else { filter.resolutions.insert(r) }
                    }
                }
            }

            tile("HDR / Dolby Vision only", count: hdrCount, on: filter.hdrOnly) { filter.hdrOnly.toggle() }

            if let networkName {
                Divider()
                networkRow(networkName)
            }
        }
        .padding(14)
    }

    /// One full-width line, so a long network name is cut short instead of squeezed into a column. Tapping it
    /// switches or manages networks, when there is something to offer.
    @ViewBuilder private func networkRow(_ name: String) -> some View {
        let canSwitch = SavedNetworks.canChoose(Connectivity.shared.detected) && !SavedNetworks.shared.networks.isEmpty
        let line = HStack(spacing: 6) {
            Image(systemName: "network")
            Text("Saved for \(name)").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if canSwitch || onManageNetworks != nil {
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(theme.accent)
            }
        }
        .font(.archivo(.footnote))
        .foregroundStyle(.secondary)
        .frame(minHeight: 28)
        .contentShape(Rectangle())

        if canSwitch || onManageNetworks != nil {
            Menu {
                NetworkPicker()
                if let onManageNetworks {
                    Button("Manage networks…", systemImage: "gearshape", action: onManageNetworks)
                }
            } label: { line }
            .buttonStyle(.plain)
        } else {
            line
        }
    }

    /// One choice. A choice with nothing behind it is dimmed, but can still be switched off.
    private func tile(_ title: String, count: Int, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.archivo(.footnote, weight: .semibold))
                Text("\(count)").font(.archivo(.caption2)).monospacedDigit().opacity(0.65)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(on ? theme.onAccent : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(on ? theme.accent : Color.secondary.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on && count == 0)
        .opacity(!on && count == 0 ? 0.4 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
