import SwiftUI

/// Library sections (Watching, Completed, Plan to Watch), each ordered by most recent activity.
/// Simkl's library when Simkl is connected, otherwise the active profile's local library.
///
/// Layout: a row of glass filter chips, then the sections as plain headers over poster grids. Nothing is pinned and
/// no header has its own background, so there is no second bar to meet the navigation bar (that join was the seam).
/// The nav bar uses the system's soft scroll edge, so posters melt under it instead of being cut off.
struct LibraryView: View {
    @Environment(SimklStore.self) private var simkl
    @Environment(LibraryPrefs.self) private var prefs
    @Environment(LocalLibrary.self) private var local
    @Environment(WatchHistory.self) private var history
    @Environment(ProfileStore.self) private var profiles
    @Environment(ThemeStore.self) private var theme
    @Environment(ShellNav.self) private var shellNav
    /// Which section the chips show: "all", "calendar" or a section id.
    @State private var filter = "all"
    /// Comma-separated ids of the collapsed sections; remembered between launches.
    @AppStorage("library.collapsed") private var collapsedRaw = ""
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)]

    private struct LibSection: Identifiable {
        let id: String; let title: String; let symbol: String; let items: [MetaPreview]
    }

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    private func toggle(_ id: String) {
        var s = collapsed
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        withAnimation(.snappy(duration: 0.3)) { collapsedRaw = s.sorted().joined(separator: ",") }
    }

    // MARK: Data

    private var sections: [LibSection] {
        prefs.usesSimkl(simkl) ? simklSections : localSections
    }

    /// Simkl returns each list already newest-activity-first (see SimklStore.sync).
    private var simklSections: [LibSection] {
        func items(_ key: String) -> [MetaPreview] { simkl.library.first { $0.id == "simkl-\(key)" }?.items ?? [] }
        return make([("watching", "Watching", "eye.fill", items("watching")),
                     ("completed", "Completed", "checkmark.circle.fill", items("completed")),
                     ("plan", "Plan to Watch", "bookmark.fill", items("plantowatch"))])
    }

    private var localSections: [LibSection] {
        let progress = Dictionary(history.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()

        // Completed: saved titles marked watched, plus movies whose history says they finished.
        var done: [(MetaPreview, Date)] = []
        for e in local.entries where e.status == .watched {
            let played = progress[e.item.id]?.updated ?? e.alias.flatMap { progress[$0]?.updated } ?? .distantPast
            done.append((e.item, max(played, e.added)))
            seen.insert(e.item.id); if let a = e.alias { seen.insert(a) }
        }
        for h in history.entries where h.isFinished && h.item.type != "series" && !seen.contains(h.id) {
            done.append((h.item, h.updated)); seen.insert(h.id)
        }

        // Watching: started and not finished (series count while there is progress), not already completed.
        let watching = history.entries
            .filter { $0.position > 30 && ($0.item.type == "series" || !$0.isFinished) && !seen.contains($0.id) }
            .sorted { $0.updated > $1.updated }
            .map(\.item)

        let plan = local.entries.filter { $0.status == .planToWatch }.sorted { $0.added > $1.added }.map(\.item)
        return make([("watching", "Watching", "eye.fill", watching),
                     ("completed", "Completed", "checkmark.circle.fill", done.sorted { $0.1 > $1.1 }.map(\.0)),
                     ("plan", "Plan to Watch", "bookmark.fill", plan)])
    }

    private func make(_ raw: [(String, String, String, [MetaPreview])]) -> [LibSection] {
        raw.compactMap { id, title, symbol, items in
            items.isEmpty ? nil : LibSection(id: id, title: title, symbol: symbol, items: items)
        }
    }

    /// What the calendar follows: saved shows and wishlisted movies. Titles that were only played (the local
    /// "Watching" section comes from watch history) are not in the library, so they stay out.
    private func tracked(_ secs: [LibSection]) -> (shows: [MetaPreview], movies: [MetaPreview]) {
        var seen = Set<String>()
        // Simkl's sections are its saved lists; on this device only `local.entries` is what the user saved.
        let saved = prefs.usesSimkl(simkl) ? secs.flatMap(\.items) : local.entries.map(\.item)
        let shows = saved.filter { $0.type == "series" && seen.insert($0.id).inserted }
        let movies = (secs.first { $0.id == "plan" }?.items ?? []).filter { $0.type != "series" && seen.insert($0.id).inserted }
        return (shows, movies)
    }

    private var subtitle: String {
        switch prefs.source(simkl) {
        case .simkl: return "Synced with Simkl"
        case .pair: return "Synced with Pear.pair"
        case .local: return "\(simkl.name(for: profiles.active)) · On this device"
        }
    }

    // MARK: View

    var body: some View {
        let secs = sections
        let active = secs.contains { $0.id == filter } || (filter == "calendar" && !secs.isEmpty) ? filter : "all"
        let shown = active == "all" ? secs : secs.filter { $0.id == active }
        NavigationStack(path: shellNav.binding(for: .library)) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !secs.isEmpty { chips(secs, active: active) }
                    if active == "calendar" {
                        let t = tracked(secs)
                        LibraryCalendar(shows: t.shows, movies: t.movies)
                    }
                    ForEach(shown) { sec in
                        let open = active != "all" || !collapsed.contains(sec.id)
                        VStack(alignment: .leading, spacing: 12) {
                            header(sec, open: open, collapsible: active == "all")
                            if open {
                                LazyVGrid(columns: columns, spacing: 18) {
                                    ForEach(sec.items) { PosterCard(item: $0, width: nil, showsTitle: true) }
                                }
                                .padding(.horizontal, 16)
                                .transition(.opacity)
                            }
                        }
                        .padding(.top, 20)
                    }
                }
                .padding(.bottom, 32)
                .animation(.snappy(duration: 0.3), value: active)
            }
            .scrollIndicators(.hidden)
            .collapsesSidebarOnScroll()
            .overlay {
                if secs.isEmpty {
                    if prefs.usesSimkl(simkl) {
                        if simkl.isSyncing { ProgressView() }
                        else { ContentUnavailableView("Nothing here yet", systemImage: "books.vertical",
                            description: Text("Titles you add on Simkl show up here.")) }
                    } else {
                        ContentUnavailableView("Your library is empty", systemImage: "books.vertical",
                            description: Text("Tap Add to Watchlist on any title to save it to \(simkl.name(for: profiles.active))'s library. Connect Simkl in Settings to sync across devices."))
                    }
                }
            }
            .refreshable {
                defer {
                    if active == "calendar" {
                        let t = tracked(sections)
                        Task { await ReleaseCalendar.shared.load(shows: t.shows, movies: t.movies, force: true) }
                    }
                }
                if prefs.autoSync && simkl.isConnected && prefs.source(simkl) != .pair {
                    await prefs.sync(simkl: simkl, library: local, history: history, force: true)
                } else if prefs.usesSimkl(simkl) {
                    await simkl.sync(force: true)
                }
            }
            .shellDestinations()
            .navigationTitle("Library")
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.large)
            .profileToolbar()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { DownloadsView() } label: { Image(systemName: "arrow.down.circle") }
                        .accessibilityLabel("Downloads")
                }
            }
        }
    }

    /// Filter chips: All, then one per section with its count. The selected one is tinted glass.
    private func chips(_ secs: [LibSection], active: String) -> some View {
        let total = secs.reduce(0) { $0 + $1.items.count }
        return ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    chip(id: "all", title: "All", symbol: "square.grid.2x2.fill", count: total, active: active)
                    chip(id: "calendar", title: "Calendar", symbol: "calendar", count: nil, active: active)
                    ForEach(secs) { chip(id: $0.id, title: $0.title, symbol: $0.symbol, count: $0.items.count, active: active) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .pointerDragScroll()
        }
        .scrollIndicators(.hidden)
        .reportsRowDrag(id: "library-chips")
        .sensoryFeedback(.selection, trigger: active)
    }

    private func chip(id: String, title: String, symbol: String, count: Int?, active: String) -> some View {
        let on = id == active
        return Button { withAnimation(.snappy(duration: 0.3)) { filter = id } } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .bold))
                Text(title).font(.archivo(.subheadline, weight: .semibold))
                if let count { Text("\(count)").font(.archivo(.subheadline, weight: .medium)).opacity(0.65) }
            }
            .foregroundStyle(on ? theme.onAccent : Color.primary)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .glassEffect(on ? .regular.tint(theme.accent).interactive() : .regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title), \($0) titles" } ?? title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Plain section header: no background, not pinned. Tap to collapse (only while showing All).
    private func header(_ sec: LibSection, open: Bool, collapsible: Bool) -> some View {
        Button { toggle(sec.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: sec.symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(theme.accent)
                Text(sec.title).font(.archivo(.title3, weight: .bold))
                Text("\(sec.items.count)").font(.archivo(.subheadline, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if collapsible {
                    Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 0 : -90))
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!collapsible)
        .accessibilityLabel("\(sec.title), \(sec.items.count) titles")
        .accessibilityValue(collapsible ? (open ? "Expanded" : "Collapsed") : "")
        .accessibilityHint(collapsible ? "Double tap to \(open ? "collapse" : "expand")" : "")
    }
}
