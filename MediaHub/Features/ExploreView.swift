import SwiftUI

struct ExploreView: View {
    private struct Saved: Codable { var name: String; var filter: DiscoverFilter }
    private static let moods: [(String, Set<Int>, Set<Int>)] = [
        ("Easy night", [35, 10751], [35, 10751]), ("On edge", [53, 80], [80, 9648]),
        ("Mind-bending", [878, 9648], [10765, 9648]), ("Adrenaline", [28], [10759]),
        ("Feel it", [18, 10749], [18])]

    @Environment(ThemeStore.self) private var theme
    @Environment(ContentPrefs.self) private var contentPrefs
    @Environment(AddonStore.self) private var store
    @Environment(ShellNav.self) private var shellNav
    @Environment(WatchHistory.self) private var history
    @Environment(LocalLibrary.self) private var library
    @AppStorage("discover.hideWatched") private var hideWatched = true
    @State private var skips = 0
    @AppStorage("tmdb.key") private var tmdbKey = ""
    @AppStorage("discover.saved") private var savedRaw = Data()
    @State private var filter = DiscoverFilter()
    @State private var items: [MetaPreview] = []
    @State private var themes: [ThemeRow] = []
    @State private var genres: [TMDBClient.Genre] = []
    @State private var page = 0
    @State private var loading = false
    @State private var done = false
    @State private var loadedKey = ""
    @State private var editing = false
    @State private var peek: MetaPreview?
    @State private var pending: MetaPreview?
    @State private var opened: MetaPreview?

    private var visible: [MetaPreview] {
        hideWatched ? items.filter { history.entry(for: $0.id)?.isTitleWatched != true } : items
    }
    /// One well-rated title to settle on. It changes daily, and "Not this one" moves along.
    private var pick: MetaPreview? {
        let good = visible.filter { ($0.rating ?? 0) >= 6.5 }
        let pool = good.isEmpty ? visible : good
        guard !pool.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .year, for: .now) ?? 0
        return pool[(day + skips) % pool.count]
    }

    private var saved: [Saved] { (try? JSONDecoder().decode([Saved].self, from: savedRaw)) ?? [] }
    private var key: String {
        "\(filter.kind)|\(filter.genres.sorted())|\(filter.decade)|\(filter.minRating)|\(filter.maxMinutes)|\(filter.language)|\(filter.sort)|\(contentPrefs.rules.categoryKey)|\(tmdbKey)"
    }
    private var untouched: Bool { filter == DiscoverFilter(kind: filter.kind) }

    var body: some View {
        NavigationStack(path: shellNav.binding(for: .explore)) {
            Group {
                if tmdbKey.isEmpty && !TMDBClient.hasProxy {
                    ContentUnavailableView("Discover needs TMDB", systemImage: "safari",
                        description: Text("Add a TMDB API key in Settings → Integrations."))
                } else { content }
            }
            .navigationTitle("Discover")
            .profileToolbar()
            .shellDestinations()
            .navigationDestination(item: $opened) { DetailView(item: $0) }
        }
        .sheet(isPresented: $editing) {
            DiscoverFilterSheet(filter: $filter, genres: genres.filter { !contentPrefs.rules.hidesGenre($0.id) }) { name in
                let list = saved.filter { $0.name != name } + [Saved(name: name, filter: filter)]
                savedRaw = (try? JSONEncoder().encode(list)) ?? savedRaw
            }
        }
        .sheet(item: $peek, onDismiss: { opened = pending; pending = nil }) { item in
            DiscoverPeek(item: item) { pending = item; peek = nil }
        }
        .task(id: filter.kind) { genres = await TMDBClient.shared.genres(filter.kind) }
        .task(id: key) {
            guard key != loadedKey else { return }
            items = []; page = 0; skips = 0; done = false; loading = false
            await loadMore()
            if !Task.isCancelled { loadedKey = key }
        }
        .task(id: contentPrefs.rules.categoryKey) {
            await ThemeCatalog.load(count: ThemeCatalog.exploreCandidates, offset: ThemeCatalog.homeCandidates, limit: 16,
                                    rules: contentPrefs.rules, enrichWith: store.enrichmentAddon) { themes = $0 }
        }
    }

    private var content: some View {
        let pick = self.pick
        let rest = visible.filter { $0.id != pick?.id }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Picker("Type", selection: Binding(get: { filter.kind }, set: { filter.kind = $0; filter.genres = [] })) {
                    Text("Movies").tag("movie"); Text("Shows").tag("tv")
                }
                .pickerStyle(.segmented).padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 6) {
                    phrase("I have", $filter.maxMinutes, [(0, "all night"), (30, "half an hour"), (60, "an hour"),
                        (90, "90 minutes"), (120, "two hours"), (150, "2½ hours")])
                    phrase("for something from", $filter.decade, [(0, "any year")]
                        + stride(from: 2020, through: 1950, by: -10).map { ($0, "the \(String($0))s") })
                    phrase("rated", $filter.minRating, [(0, "anything")] + [5, 6, 7, 8].map { ($0, "\($0) or higher") })
                }
                .font(.archivo(.title2, weight: .bold)).padding(.horizontal, 16)

                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        chip("Filters", on: false) { editing = true }
                        if !untouched { chip("Reset", on: false) { filter = DiscoverFilter(kind: filter.kind) } }
                        ForEach(saved, id: \.name) { s in
                            chip(s.name, on: filter == s.filter) { filter = s.filter }
                                .contextMenu {
                                    Button("Delete", role: .destructive) {
                                        savedRaw = (try? JSONEncoder().encode(saved.filter { $0.name != s.name })) ?? savedRaw
                                    }
                                }
                        }
                        ForEach(Self.moods, id: \.0) { mood in
                            let ids = filter.kind == "tv" ? mood.2 : mood.1
                            chip(mood.0, on: filter.genres == ids) { filter.genres = filter.genres == ids ? [] : ids }
                        }
                    }
                    .padding(.horizontal, 16).pointerDragScroll()
                }
                .scrollIndicators(.hidden).reportsRowDrag(id: "explore-genres")

                if let pick { pickCard(pick) }

                if !items.isEmpty {
                    HStack {
                        Text("More to explore").font(.archivo(.title3, weight: .bold))
                        Spacer()
                        Toggle("Hide watched", isOn: $hideWatched)
                            .toggleStyle(.button).font(.archivo(.footnote, weight: .semibold))
                    }
                    .padding(.horizontal, 16)
                }

                rows(Array(rest.prefix(5)))
                if untouched {
                    let type = filter.kind == "tv" ? "series" : "movie"
                    ForEach(Array(themes.compactMap { $0.filtered(type: type) }.prefix(ThemeCatalog.exploreRows))) { ThemeCarousel(row: $0) }
                }
                rows(Array(rest.dropFirst(5)))

                Color.clear.frame(height: 1).task(id: page) { if page > 0 { await loadMore() } }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(24) }
                else if visible.isEmpty && done {
                    ContentUnavailableView("Nothing matches", systemImage: "film.stack",
                        description: Text("Loosen a filter or show watched titles."))
                }
            }
            .padding(.vertical, 8)
        }
        .collapsesSidebarOnScroll()
        .refreshable { items = []; page = 0; skips = 0; done = false; await loadMore() }
    }

    private func phrase(_ lead: String, _ value: Binding<Int>, _ options: [(Int, String)]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(lead).foregroundStyle(.secondary)
            Menu {
                Picker(lead, selection: value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
            } label: {
                Text(options.first { $0.0 == value.wrappedValue }?.1 ?? "").underline().foregroundStyle(theme.accent)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func pickCard(_ item: MetaPreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tonight’s pick").font(.archivo(.title3, weight: .bold))
            Button { peek = item } label: {
                VStack(alignment: .leading, spacing: 8) {
                    DiscoverArt(url: item.backdropURL)
                    Text(item.name).font(.archivo(.title2, weight: .bold)).lineLimit(2)
                    Text(caption(item)).font(.archivo(.caption)).foregroundStyle(theme.accent)
                    Text(item.description ?? "").font(.archivo(.subheadline)).foregroundStyle(.secondary).lineLimit(3)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle()).posterContextMenu(item)
            HStack(spacing: 10) {
                Button { peek = item } label: { Text("See it").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button { withAnimation { skips += 1 } } label: { Text("Not this one").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                saveButton(item)
            }
            .font(.archivo(.subheadline, weight: .semibold))
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.horizontal, 16)
    }

    private func saveButton(_ item: MetaPreview) -> some View {
        let inList = library.entry(for: item.id) != nil
        return Button {
            if inList { TitleActions.removeFromList(item, library: library) }
            else { library.set(item, status: .planToWatch) }
        } label: {
            Image(systemName: inList ? "bookmark.fill" : "bookmark").frame(width: 24, height: 24)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(inList ? "Remove from Library" : "Add to Library")
    }

    private func rows(_ list: [MetaPreview]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16)], spacing: 18) {
            ForEach(list) { item in
                HStack(alignment: .top, spacing: 12) {
                    Button { peek = item } label: {
                        HStack(alignment: .top, spacing: 12) {
                            DiscoverPoster(url: item.posterURL)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.name).font(.archivo(.headline)).lineLimit(2)
                                Text(caption(item)).font(.archivo(.caption)).foregroundStyle(theme.accent).lineLimit(2)
                                Text(item.description ?? "").font(.archivo(.footnote)).foregroundStyle(.secondary).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle()).posterContextMenu(item)
                    saveButton(item)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func caption(_ item: MetaPreview) -> String {
        let names: [String] = genres.filter { item.genreIDs?.contains($0.id) == true }.prefix(3).map(\.name)
        let year: [String] = item.releaseInfo.map { [$0] } ?? []
        let score: [String] = item.rating.map { $0 > 0 ? ["★ " + String(format: "%.1f", $0)] : [] } ?? []
        return (score + year + names).joined(separator: " · ")
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.archivo(.footnote, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(on ? theme.accent : Color.secondary.opacity(0.18), in: Capsule())
                .foregroundStyle(on ? theme.onAccent : Color.primary)
        }
        .buttonStyle(PressableStyle())
    }

    private func loadMore() async {
        guard !loading, !done else { return }
        let wanted = key, f = filter, rules = contentPrefs.rules
        loading = true
        defer { if wanted == key { loading = false } }
        let next = page + 1
        let raw = (try? await TMDBClient.shared.browse(f, page: next, rules: rules)) ?? []
        let kept = await TitleClassifier.shared.filter(raw, rules: rules)
        guard wanted == key, !Task.isCancelled else { return }
        page = next
        done = raw.isEmpty || next >= 40
        let known = Set(items.map(\.id))
        items += kept.filter { !known.contains($0.id) }
    }
}
