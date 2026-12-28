import SwiftUI

struct ExploreView: View {
    private struct Saved: Codable { var name: String; var filter: DiscoverFilter }
    private static let moods: [(String, Set<Int>, Set<Int>)] = [
        ("😄 Easy night", [35, 10751], [35, 10751]), ("🔪 On edge", [53, 80], [80, 9648]),
        ("🌀 Mind-bending", [878, 9648], [10765, 9648]), ("💥 Adrenaline", [28], [10759]),
        ("🥲 Feel it", [18, 10749], [18])]

    @Environment(ThemeStore.self) private var theme
    @Environment(ContentPrefs.self) private var contentPrefs
    @Environment(AddonStore.self) private var store
    @Environment(ShellNav.self) private var shellNav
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
            items = []; page = 0; done = false; loading = false
            await loadMore()
            if !Task.isCancelled { loadedKey = key }
        }
        .task(id: contentPrefs.rules.categoryKey) {
            await ThemeCatalog.load(count: ThemeCatalog.exploreCandidates, offset: ThemeCatalog.homeCandidates, limit: 16,
                                    rules: contentPrefs.rules, enrichWith: store.enrichmentAddon) { themes = $0 }
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Picker("Type", selection: Binding(get: { filter.kind }, set: { filter.kind = $0; filter.genres = [] })) {
                    Text("Movies").tag("movie"); Text("Shows").tag("tv")
                }
                .pickerStyle(.segmented).padding(.horizontal, 16)

                HStack(spacing: 10) {
                    Button { editing = true } label: { Label("Tune", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button { Task { await surprise() } } label: { Label("Surprise me", systemImage: "dice.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
                .font(.archivo(.subheadline, weight: .semibold)).padding(.horizontal, 16)

                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        if !untouched { chip("Reset", on: false) { filter = DiscoverFilter(kind: filter.kind) } }
                        ForEach(saved, id: \.name) { s in
                            chip("★ " + s.name, on: filter == s.filter) { filter = s.filter }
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

                cards(Array(items.prefix(6)))
                if untouched {
                    let type = filter.kind == "tv" ? "series" : "movie"
                    ForEach(Array(themes.compactMap { $0.filtered(type: type) }.prefix(ThemeCatalog.exploreRows))) { ThemeCarousel(row: $0) }
                }
                cards(Array(items.dropFirst(6)))

                Color.clear.frame(height: 1).task(id: items.count) { if !items.isEmpty { await loadMore() } }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(24) }
                else if items.isEmpty && done {
                    ContentUnavailableView("Nothing matches", systemImage: "film.stack", description: Text("Loosen a filter and try again."))
                }
            }
            .padding(.vertical, 8)
        }
        .collapsesSidebarOnScroll()
        .refreshable { items = []; page = 0; done = false; await loadMore() }
    }

    private func cards(_ list: [MetaPreview]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16)], spacing: 22) {
            ForEach(list) { item in
                Button { peek = item } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        DiscoverArt(url: item.backdropURL)
                            .overlay(alignment: .topTrailing) {
                                if let r = item.rating {
                                    Label(String(format: "%.1f", r), systemImage: "star.fill")
                                        .font(.archivo(.caption, weight: .bold)).foregroundStyle(.white)
                                        .padding(8).background(.black.opacity(0.65), in: Capsule()).padding(8)
                                }
                            }
                        Text(item.name).font(.archivo(.title3, weight: .bold)).lineLimit(1)
                        Text(caption(item))
                            .font(.archivo(.caption)).foregroundStyle(theme.accent)
                        Text(item.description ?? "").font(.archivo(.subheadline)).foregroundStyle(.secondary).lineLimit(3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(.horizontal, 16)
    }

    private func caption(_ item: MetaPreview) -> String {
        let names: [String] = genres.filter { item.genreIDs?.contains($0.id) == true }.prefix(3).map(\.name)
        let year: [String] = item.releaseInfo.map { [$0] } ?? []
        return (year + names).joined(separator: " · ")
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
        let next = page + 1
        let raw = (try? await TMDBClient.shared.browse(f, page: next, rules: rules)) ?? []
        let kept = await TitleClassifier.shared.filter(raw, rules: rules)
        guard wanted == key, !Task.isCancelled else { return }
        page = next
        done = raw.isEmpty || next >= 40
        let known = Set(items.map(\.id))
        items += kept.filter { !known.contains($0.id) }
        loading = false
    }

    private func surprise() async {
        let rules = contentPrefs.rules
        let raw = (try? await TMDBClient.shared.browse(filter, page: Int.random(in: 1...5), rules: rules)) ?? []
        let kept = await TitleClassifier.shared.filter(raw, rules: rules)
        peek = kept.randomElement() ?? items.randomElement()
    }
}
