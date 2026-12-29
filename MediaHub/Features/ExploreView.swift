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
    @State private var shelves: [(title: String, items: [MetaPreview])] = []
    @State private var suggestedKey = ""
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
    @State private var peekSource: String?
    /// How much of the leading edge the glass sidebar covers (0 on a phone, or with the flat sidebar).
    @Environment(\.sidebarInset) private var sidebarInset
    @Environment(\.pageActive) private var pageActive
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var peekZoom
    @State private var pending: MetaPreview?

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
            // The system title would sit under the glass sidebar, so the page draws its own there.
            #if !os(macOS)
            .toolbar(sidebarInset > 0 ? .hidden : .automatic, for: .navigationBar)
            #endif
            .environment(\.zoomNamespace, peekZoom)
            .profileToolbar()
            .shellDestinations()
        }
        .sheet(isPresented: $editing) {
            DiscoverFilterSheet(filter: $filter, genres: genres.filter { !contentPrefs.rules.hidesGenre($0.id) }) { name in
                let list = saved.filter { $0.name != name } + [Saved(name: name, filter: filter)]
                savedRaw = (try? JSONEncoder().encode(list)) ?? savedRaw
            }
        }
        // Push onto the stack's own path: a page shown outside it is lost as soon as a link inside it pushes.
        .sheet(item: $peek, onDismiss: {
            if let item = pending { shellNav.paths[.explore, default: NavigationPath()].append(item) }
            pending = nil
        }) { item in
            DiscoverPeek(item: item) { pending = item; peek = nil }
                .zoomDestination(peekSource, in: peekZoom)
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
        var sections: [(title: String, items: [MetaPreview])] = []
        if untouched {
            for shelf in shelves {
                let items = shelf.items.filter { !skip.contains($0.id) && !heroIDs.contains($0.id) }
                if !items.isEmpty { sections.append((title: shelf.title, items: items)) }
            }
        }
        let shelved = Set(sections.flatMap { $0.items.map(\.id) })
        let rest = shown.filter { !heroIDs.contains($0.id) && !shelved.contains($0.id) }
        let ambient = hero.first { $0.item.id == focus }?.item ?? hero.first?.item
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if sidebarInset > 0 {
                    Text("Discover").font(.archivo(.largeTitle, weight: .heavy)).padding(.horizontal, 16)
                }

                topBar

                sentence

                chips

                if !hero.isEmpty {
                    Text("Tonight’s picks").font(.archivo(.title3, weight: .bold)).padding(.horizontal, 16)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(hero, id: \.item.id) { card($0.item, why: $0.why) }
                        }
                        .scrollTargetLayout().pointerDragScroll()
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned).scrollPosition(id: $focus)
                    .scrollIndicators(.hidden).reportsRowDrag(id: "explore-hero")
                }

                ForEach(sections.prefix(2), id: \.title) { shelf($0.title, $0.items) }
                if untouched {
                    let type = filter.kind == "tv" ? "series" : "movie"
                    ForEach(Array(themes.compactMap { $0.filtered(type: type) }.prefix(ThemeCatalog.exploreRows))) { ThemeCarousel(row: $0) }
                }
                ForEach(sections.dropFirst(2), id: \.title) { shelf($0.title, $0.items) }
                if !rest.isEmpty { Text(untouched ? "More to explore" : "Matches").font(.archivo(.title3, weight: .bold)).padding(.horizontal, 16) }
                rows(rest)

                Color.clear.frame(height: 1).task(id: page) { if page > 0 { await loadMore() } }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(24) }
                else if shown.isEmpty && done {
                    ContentUnavailableView("Nothing matches", systemImage: "film.stack",
                        description: Text("Remove a filter or two."))
                }
            }
            .padding(.vertical, 8)
            .clipped()
        }
        // Only the content keeps clear of the sidebar; the backdrop added next runs on beneath the glass.
        .modifier(SidebarStackFrame(width: sidebarInset, bleeds: false, active: pageActive))
        .background {
            Color.clear.overlay { if let ambient { AmbientPoster(url: ArtworkRotation.shared.url(for: ambient, role: .poster)).opacity(0.35) } }
                .clipped().ignoresSafeArea().animation(.easeInOut(duration: 0.5), value: ambient?.id)
        }
        .sidebarBleed()
        .collapsesSidebarOnScroll()
        .refreshable { items = []; page = 0; done = false; await loadMore(); suggestedKey = ""; await suggest() }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Picker("Type", selection: Binding(get: { filter.kind }, set: { filter = DiscoverFilter(kind: $0) })) {
                Text("Movies").tag("movie"); Text("Shows").tag("tv")
            }
            .pickerStyle(.segmented).frame(maxWidth: 220)
            Spacer(minLength: 0)
            Button { editing = true } label: {
                Label("Filters", systemImage: "line.3.horizontal.decrease")
                    .font(.archivo(.subheadline, weight: .bold))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .foregroundStyle(untouched ? theme.accent : theme.onAccent)
                    .background(untouched ? theme.accent.opacity(0.16) : theme.accent, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.horizontal, 16)
    }

    private var sentence: some View {
        VStack(alignment: .leading, spacing: 8) {
            phrase("I have", $filter.maxMinutes, [(0, "all night"), (30, "half an hour"), (60, "an hour"),
                (90, "90 minutes"), (120, "two hours"), (150, "2½ hours")])
            phrase("for something from", $filter.decade, [(0, "any year")]
                + stride(from: 2020, through: 1950, by: -10).map { ($0, "the \(String($0))s") })
            phrase("rated", $filter.minRating, [(0, "anything")] + [5, 6, 7, 8].map { ($0, "\($0) or higher") })
        }
        .font(.archivo(.title2, weight: .bold)).padding(.horizontal, 16)
    }

    private var chips: some View {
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
    }

    private func phrase(_ lead: String, _ value: Binding<Int>, _ options: [(Int, String)]) -> some View {
        HStack(spacing: 8) {
            Text(lead).foregroundStyle(.secondary)
            Menu {
                Picker(lead, selection: value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
            } label: {
                HStack(spacing: 5) {
                    Text(options.first { $0.0 == value.wrappedValue }?.1 ?? "")
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).opacity(0.7)
                }
                .foregroundStyle(theme.accent).padding(.horizontal, 11).padding(.vertical, 3)
                .background(theme.accent.opacity(0.14), in: Capsule())
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func caption(_ item: MetaPreview) -> String {
        let names = genres.filter { item.genreIDs?.contains($0.id) == true }.prefix(2).map(\.name)
        return ([item.releaseInfo].compactMap { $0 } + names).joined(separator: " · ")
    }

    private func card(_ item: MetaPreview, why: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { open(item, from: "hero-" + item.id) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    DiscoverArt(url: ArtworkRotation.shared.url(for: item, role: .backdrop))
                        .overlay(alignment: .topLeading) {
                            if !why.isEmpty {
                                Text(why).font(.archivo(.caption2, weight: .bold)).lineLimit(1)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(.ultraThinMaterial, in: Capsule()).padding(8)
                            }
                        }
                        .zoomSource(cornerRadius: 16, id: "hero-" + item.id)
                    Text(item.name).font(.archivo(.title3, weight: .heavy)).lineLimit(1).padding(.top, 4)
                    Text([item.rating.map { String(format: "★ %.1f", $0) }, caption(item)].compactMap { $0 }.joined(separator: " · "))
                        .font(.archivo(.caption, weight: .semibold)).foregroundStyle(theme.accent).lineLimit(1)
                    Text(item.description ?? "").font(.archivo(.footnote)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle()).posterContextMenu(item)
            HStack(spacing: 8) {
                Button { open(item, from: "hero-" + item.id) } label: { Text("See it").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                Button { Haptics.tap(); withAnimation { dismissed += item.id + "," } } label: { Text("Not this one").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                saveButton(item).buttonStyle(.bordered)
            }
            .buttonBorderShape(.capsule).font(.archivo(.subheadline, weight: .semibold))
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .containerRelativeFrame(.horizontal) { w, _ in min(w * 0.9, 420) }
    }

    private func open(_ item: MetaPreview, from source: String) {
        peekSource = source
        peek = item
    }

    private func saveButton(_ item: MetaPreview) -> some View {
        let inList = library.entry(for: item.id) != nil
        return Button {
            Haptics.tap()
            if inList { TitleActions.removeFromList(item, library: library) }
            else { library.set(item, status: .planToWatch) }
        } label: { Image(systemName: inList ? "bookmark.fill" : "bookmark").frame(width: 24, height: 24).contentShape(Rectangle()) }
        .accessibilityLabel(inList ? "Remove from Library" : "Add to Library")
    }

    private func rows(_ list: [MetaPreview]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 12)], spacing: 12) {
            ForEach(list) { row($0) }
        }
        .padding(.horizontal, 16)
    }

    /// A sideways shelf of list rows, three to a column.
    private func shelf(_ title: String, _ list: [MetaPreview]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.archivo(.title3, weight: .bold)).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                shelfColumns(list)
                    .scrollTargetLayout().pointerDragScroll()
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).reportsRowDrag(id: "explore-\(title)")
        }
    }

    /// Lazy, so the glass rows off to the side aren't built and blurred until they are swiped to. At large text
    /// sizes the columns stop being the same height, which only the eager stack measures correctly.
    @ViewBuilder private func shelfColumns(_ list: [MetaPreview]) -> some View {
        let columns = ForEach(Array(stride(from: 0, to: list.count, by: 3)), id: \.self) { start in
            VStack(spacing: 10) { ForEach(list[start..<min(start + 3, list.count)]) { row($0) } }
                .containerRelativeFrame(.horizontal) { w, _ in min(w * 0.88, 400) }
        }
        if typeSize > .xLarge {
            HStack(alignment: .top, spacing: 12) { columns }
        } else {
            LazyHStack(alignment: .top, spacing: 12) { columns }
        }
    }

    private func row(_ item: MetaPreview) -> some View {
        let sum: Int = item.id.utf8.reduce(0) { $0 + Int($1) }
        let tilt: Double = sum.isMultiple(of: 2) ? 1 : -1
        return HStack(spacing: 8) {
            Button { open(item, from: "row-" + item.id) } label: {
                HStack(spacing: 16) {
                    DiscoverPoster(url: ArtworkRotation.shared.url(for: item, role: .poster))
                        .zoomSource(cornerRadius: 12, id: "row-" + item.id)
                        .frame(width: 84).rotationEffect(.degrees(tilt * 2.5))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.archivo(.headline, weight: .heavy)).lineLimit(2)
                        Text([item.rating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil }, caption(item)].compactMap { $0 }.joined(separator: " · "))
                            .font(.archivo(.caption, weight: .semibold)).foregroundStyle(theme.accent).lineLimit(1)
                        Text(item.description ?? "").font(.archivo(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle()).posterContextMenu(item)
            saveButton(item).buttonStyle(.plain).foregroundStyle(theme.accent)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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

    /// Picks from recent watches and saves, then shelves for finding something else.
    /// Loads once per type, so coming back from a title doesn't reshuffle the page. Pull to refresh for a new mix.
    private func suggest() async {
        let kind = filter.kind, rules = contentPrefs.rules
        let wanted = "\(kind)|\(rules.categoryKey)|\(tmdbKey)"
        guard wanted != suggestedKey else { return }
        forYou = []; shelves = []; suggestedKey = ""
        let type = kind == "tv" ? "series" : "movie"
        let watched = (history.entries + history.archive).sorted { $0.updated > $1.updated }.map(\.item)
        var known = Set<String>()
        let seeds = (watched + library.entries.map(\.item)).filter { $0.type == type && known.insert($0.id).inserted }
        var score: [String: Double] = [:], found: [String: (item: MetaPreview, why: String)] = [:]
        for (n, seed) in seeds.prefix(10).enumerated() {
            let recs = (try? await TMDBClient.shared.recommendations(for: seed.id, type: seed.type)) ?? []
            for (rank, r) in recs.enumerated() where (r.rating ?? 0) >= 7 {
                score[r.id, default: 0] += (1 - Double(n) * 0.06) / (1 + Double(rank) * 0.15) * ((r.rating ?? 0) / 10)
                if found[r.id] == nil { found[r.id] = (r, "Because of \(seed.name)") }
            }
        }
        let unseen = { (i: MetaPreview) in !known.contains(i.id) && history.entry(for: i.id) == nil && library.entry(for: i.id) == nil }
        let mine = await TitleClassifier.shared.filter(found.values.map(\.item).filter(unseen), rules: rules)
            .sorted { score[$0.id, default: 0] > score[$1.id, default: 0] }.prefix(12).compactMap { found[$0.id] }

        var f = DiscoverFilter(kind: kind); f.gems = true
        let gemFilter = f
        let code = ["ko", "ja", "fr", "es", "it", "de", "ar"].randomElement() ?? "ko"
        f = DiscoverFilter(kind: kind); f.language = code; f.minRating = 7
        let worldFilter = f
        f = DiscoverFilter(kind: kind); f.sort = DiscoverSort.topRated.rawValue
        let greatFilter = f
        async let new = TMDBClient.shared.fresh(kind, rules: rules)
        async let gems = TMDBClient.shared.browse(gemFilter, page: Int.random(in: 1...4), rules: rules)
        async let world = TMDBClient.shared.browse(worldFilter, page: 1, rules: rules)
        async let greats = TMDBClient.shared.browse(greatFilter, page: Int.random(in: 1...4), rules: rules)
        let language = Locale.current.localizedString(forLanguageCode: code) ?? code
        let lists: [(String, [MetaPreview])] = [("New and highly rated", await new), ("Hidden gems", (try? await gems) ?? []),
                     ("Acclaimed in \(language)", (try? await world) ?? []), ("All-time greats", (try? await greats) ?? [])]

        var used = Set(mine.map(\.item.id))
        var built: [(title: String, items: [MetaPreview])] = []
        for (title, list) in lists {
            let kept = await TitleClassifier.shared.filter(list.filter(unseen), rules: rules)
            let items = Array(kept.filter { used.insert($0.id).inserted }.prefix(12))
            if !items.isEmpty { built.append((title, items)) }
        }
        guard !Task.isCancelled else { return }
        forYou = mine
        shelves = built
        // An empty result is likely a failed load, so try again next time.
        if !built.isEmpty { suggestedKey = wanted }
    }

    private func loadMore() async {
        guard !loading, !done else { return }
        let wanted = key, f = filter, rules = contentPrefs.rules
        loading = true
        defer { if wanted == key { loading = false } }
        let next = page + 1
        let raw = (try? await TMDBClient.shared.browse(f, page: next, rules: rules)) ?? []
        // The European choice leaves out Latin American, Quebec and African titles in the same languages.
        var shownRules = rules
        if f.language == DiscoverFilter.europe { shownRules.hiddenCategories.insert(.foreign) }
        let kept = await TitleClassifier.shared.filter(raw, rules: shownRules)
        guard wanted == key, !Task.isCancelled else { return }
        page = next
        done = raw.isEmpty || next >= 40
        let known = Set(items.map(\.id))
        items += kept.filter { !known.contains($0.id) }
    }
}
