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
    @AppStorage("discover.dismissed") private var dismissed = ""
    @State private var forYou: [(item: MetaPreview, why: String)] = []
    @State private var focus: String?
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
    private var saved: [Saved] { (try? JSONDecoder().decode([Saved].self, from: savedRaw)) ?? [] }
    private var key: String {
        "\(filter.kind)|\(filter.genres.sorted())|\(filter.decade)|\(filter.minRating)|\(filter.maxMinutes)|\(filter.language)|\(filter.sort)|\(contentPrefs.rules.categoryKey)|\(tmdbKey)|\(filter.excluded?.sorted() ?? [])|\(filter.vibes?.sorted() ?? [])|\(filter.gems == true)|\(filter.providers?.sorted() ?? [])|\(filter.region ?? "")"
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
        .task(id: "\(filter.kind)|\(contentPrefs.rules.categoryKey)") { await suggest() }
        .task(id: contentPrefs.rules.categoryKey) {
            await ThemeCatalog.load(count: ThemeCatalog.exploreCandidates, offset: ThemeCatalog.homeCandidates, limit: 16,
                                    rules: contentPrefs.rules, enrichWith: store.enrichmentAddon) { themes = $0 }
        }
    }

    private var content: some View {
        let skip = Set(dismissed.split(separator: ",").map(String.init))
        let shown = visible.filter { !skip.contains($0.id) }
        let personal = untouched ? forYou.filter { !skip.contains($0.item.id) } : []
        let hero = personal.isEmpty ? shown.prefix(8).map { (item: $0, why: "") } : personal
        let heroIDs = Set(hero.map(\.item.id))
        let rest = shown.filter { !heroIDs.contains($0.id) }
        let ambient = hero.first { $0.item.id == focus }?.item ?? hero.first?.item
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                HStack {
                    Picker("Type", selection: Binding(get: { filter.kind }, set: { filter = DiscoverFilter(kind: $0) })) {
                        Text("Movies").tag("movie"); Text("Shows").tag("tv")
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 220)
                    Spacer()
                    Button { editing = true } label: {
                        Image(systemName: untouched ? "slider.horizontal.3" : "slider.horizontal.below.square.filled.and.square")
                    }
                    .buttonStyle(.glass).accessibilityLabel("Filters")
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        if !untouched { chip("Clear", on: false) { filter = DiscoverFilter(kind: filter.kind) } }
                        chip("Hidden gems", on: filter.gems == true) { filter.gems = filter.gems == true ? nil : true }
                        ForEach(saved, id: \.name) { s in
                            chip(s.name, on: filter == s.filter) { filter = s.filter }
                                .contextMenu { Button("Delete", role: .destructive) {
                                    savedRaw = (try? JSONEncoder().encode(saved.filter { $0.name != s.name })) ?? savedRaw
                                } }
                        }
                        ForEach(Self.moods, id: \.0) { mood in
                            let ids = filter.kind == "tv" ? mood.2 : mood.1
                            chip(mood.0, on: filter.genres == ids) { filter.genres = filter.genres == ids ? [] : ids }
                        }
                    }
                    .padding(.horizontal, 16).pointerDragScroll()
                }
                .scrollIndicators(.hidden).reportsRowDrag(id: "explore-genres")

                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(hero, id: \.item.id) { card($0.item, why: $0.why) }
                    }
                    .scrollTargetLayout().pointerDragScroll()
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollPosition(id: $focus)
                .scrollIndicators(.hidden).reportsRowDrag(id: "explore-hero")

                grid(Array(rest.prefix(9)))
                if untouched {
                    let type = filter.kind == "tv" ? "series" : "movie"
                    ForEach(Array(themes.compactMap { $0.filtered(type: type) }.prefix(ThemeCatalog.exploreRows))) { ThemeCarousel(row: $0) }
                }
                grid(Array(rest.dropFirst(9)))

                Color.clear.frame(height: 1).task(id: page) { if page > 0 { await loadMore() } }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(24) }
                else if shown.isEmpty && done {
                    ContentUnavailableView("Nothing matches", systemImage: "film.stack",
                        description: Text("Remove a filter or two."))
                }
            }
            .padding(.vertical, 8)
        }
        .background {
            Color.clear.overlay { if let ambient { DiscoverPoster(url: ArtworkRotation.shared.url(for: ambient, role: .poster)).scaleEffect(3).blur(radius: 70).opacity(0.35) } }
                .clipped().ignoresSafeArea().animation(.easeInOut(duration: 0.5), value: ambient?.id)
        }
        .collapsesSidebarOnScroll()
        .refreshable { items = []; page = 0; done = false; await loadMore(); await suggest() }
    }

    private func card(_ item: MetaPreview, why: String) -> some View {
        Button { peek = item } label: {
            DiscoverPoster(url: ArtworkRotation.shared.url(for: item, role: .poster), pixel: 900)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.archivo(.title2, weight: .heavy)).lineLimit(2)
                        Text([item.rating.map { String(format: "★ %.1f", $0) }, item.releaseInfo].compactMap { $0 }.joined(separator: "   "))
                            .font(.archivo(.footnote, weight: .semibold))
                        if !why.isEmpty { Text(why).font(.archivo(.caption)).opacity(0.8).lineLimit(1) }
                    }
                    .foregroundStyle(.white).multilineTextAlignment(.leading)
                    .padding(16).padding(.top, 60).frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PressableStyle()).posterContextMenu(item)
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 8) {
                saveButton(item)
                Button { withAnimation { dismissed += item.id + "," } } label: { Image(systemName: "hand.thumbsdown").frame(width: 24, height: 24) }
                    .accessibilityLabel("Not interested")
            }
            .buttonStyle(.glass).padding(10)
        }
        .containerRelativeFrame(.horizontal) { w, _ in min(w * 0.76, 320) }
    }

    private func saveButton(_ item: MetaPreview) -> some View {
        let inList = library.entry(for: item.id) != nil
        return Button {
            if inList { TitleActions.removeFromList(item, library: library) }
            else { library.set(item, status: .planToWatch) }
        } label: { Image(systemName: inList ? "bookmark.fill" : "bookmark").frame(width: 24, height: 24) }
        .accessibilityLabel(inList ? "Remove from Library" : "Add to Library")
    }

    private func grid(_ list: [MetaPreview]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 10)], spacing: 10) {
            ForEach(list) { item in
                Button { peek = item } label: { DiscoverPoster(url: ArtworkRotation.shared.url(for: item, role: .poster)) }
                    .buttonStyle(PressableStyle()).posterContextMenu(item).accessibilityLabel(item.name)
            }
        }
        .padding(.horizontal, 16)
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

    /// Recommendations pooled from recent watches and saves. Titles that several of them point to rank first.
    private func suggest() async {
        forYou = []
        let type = filter.kind == "tv" ? "series" : "movie"
        let watched = (history.entries + history.archive).sorted { $0.updated > $1.updated }.map(\.item)
        var known = Set<String>()
        let seeds = (watched + library.entries.map(\.item)).filter { $0.type == type && known.insert($0.id).inserted }
        var score: [String: Double] = [:], found: [String: (item: MetaPreview, why: String)] = [:]
        for (n, seed) in seeds.prefix(10).enumerated() {
            let recs = (try? await TMDBClient.shared.recommendations(for: seed.id, type: seed.type)) ?? []
            for (rank, r) in recs.enumerated() {
                score[r.id, default: 0] += (1 - Double(n) * 0.06) / (1 + Double(rank) * 0.15) * ((r.rating ?? 5) / 10)
                if found[r.id] == nil { found[r.id] = (r, "Because of \(seed.name)") }
            }
        }
        let fresh = found.values.map(\.item).filter {
            !known.contains($0.id) && history.entry(for: $0.id) == nil && library.entry(for: $0.id) == nil
        }
        let allowed = await TitleClassifier.shared.filter(fresh, rules: contentPrefs.rules)
        guard !Task.isCancelled else { return }
        forYou = allowed.sorted { score[$0.id, default: 0] > score[$1.id, default: 0] }.prefix(12).compactMap { found[$0.id] }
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
