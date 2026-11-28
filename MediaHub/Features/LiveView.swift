import SwiftUI

/// Live TV and sports, served by whichever Stremio add-ons are installed. A segmented control switches between the
/// two halves, chips pick the add-on's catalogue and its category, and a tap on a channel or match lists the streams
/// the add-ons have for it. Nothing is saved: live viewing never lands in history, the library or Simkl.
struct LiveView: View {
    @Environment(AddonStore.self) private var store
    @Environment(ShellNav.self) private var shellNav
    @AppStorage("live.kind") private var kindRaw = LiveKind.tv.rawValue
    @State private var sourceID: String?
    @State private var genre: String?
    @State private var query = ""
    @State private var items: [MetaPreview] = []
    @State private var loading = false
    @State private var failed = false
    @State private var exhausted = false
    /// Bumped by every fresh load, so an answer that arrives after the page has moved on is dropped.
    @State private var generation = 0
    @State private var picked: MetaPreview?
    /// The request chosen in the sheet; it starts once the sheet is gone (a cover can't open over a closing sheet).
    @State private var pending: PlayRequest?
    @State private var playRequest: PlayRequest?

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 12, alignment: .top)]

    // MARK: Derived state

    private var kind: LiveKind { LiveKind(rawValue: kindRaw) ?? .tv }
    private var kindBinding: Binding<LiveKind> {
        Binding(get: { kind }, set: { kindRaw = $0.rawValue })
    }
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func currentSource(_ list: [LiveSource]) -> LiveSource? {
        list.first { $0.id == sourceID } ?? list.first
    }

    /// The category in effect: a locked one, the chip the user picked, or the first one when the add-on insists on one.
    private func effectiveGenre(_ source: LiveSource?) -> String? {
        guard let source else { return nil }
        if let fixed = source.fixedGenre { return fixed }
        if let g = genre, source.genreOptions.contains(g) { return g }
        return source.genreRequired ? source.genreOptions.first : nil
    }

    /// Sent to the add-on only when it declares `search`; otherwise the box filters what is already loaded.
    private func serverSearch(_ source: LiveSource?) -> String? {
        guard let source, source.supportsSearch, searchTerm.count >= 2 else { return nil }
        return searchTerm
    }

    private func visible(serverSide: Bool) -> [MetaPreview] {
        guard !serverSide, !searchTerm.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(searchTerm) }
    }

    // MARK: Body

    var body: some View {
        let list: [LiveSource] = LiveSource.all(in: store.enabledInstalledAddons).filter { $0.kind == kind }
        let source: LiveSource? = currentSource(list)
        let genreNow: String? = effectiveGenre(source)
        let serverQuery: String? = serverSearch(source)
        let shown: [MetaPreview] = visible(serverSide: serverQuery != nil)
        let loadKey = "\(source?.id ?? "-")|\(genreNow ?? "")|\(serverQuery ?? "")|\(store.revision)"
        NavigationStack(path: shellNav.binding(for: .live)) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Live", selection: kindBinding) {
                        ForEach(LiveKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    if !list.isEmpty { searchField }
                    if list.count > 1 { sourceChips(list, current: source) }
                    if let source, !source.genreOptions.isEmpty { genreChips(source, current: genreNow) }

                    content(list: list, shown: shown)
                }
                .padding(.top, 6)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .collapsesSidebarOnScroll()
            .refreshable {
                await AddonClient.shared.clearCache()
                await reload(source: source, genre: genreNow, search: serverQuery)
            }
            .task(id: loadKey) {
                // Typing: wait for a pause before asking the add-on.
                if serverQuery != nil { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled else { return }
                await reload(source: source, genre: genreNow, search: serverQuery)
            }
            .shellDestinations()
            .navigationTitle("Live")
            .navigationBarTitleDisplayMode(.large)
            .profileToolbar()
        }
        .sheet(item: $picked, onDismiss: startPending) { item in
            LiveStreamSheet(item: item) { request in
                pending = request
                picked = nil
            }
        }
        .fullScreenCover(item: $playRequest) { request in
            PlayerScreen(request: request, provider: nil, onClose: { playRequest = nil })
        }
    }

    private func startPending() {
        guard let request = pending else { return }
        pending = nil
        playRequest = request
    }

    // MARK: Pieces

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(kind == .tv ? "Search channels" : "Search matches", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.08), in: Capsule())
        .padding(.horizontal, 16)
    }

    private func sourceChips(_ list: [LiveSource], current: LiveSource?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(list) { s in
                    LiveChip(title: s.title, selected: s.id == current?.id) {
                        sourceID = s.id
                        genre = nil
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    private func genreChips(_ source: LiveSource, current: String?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if !source.genreRequired {
                    LiveChip(title: "All", selected: current == nil) { genre = nil }
                }
                ForEach(Array(source.genreOptions.prefix(80)), id: \.self) { g in
                    LiveChip(title: g, selected: current == g) { genre = g }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func content(list: [LiveSource], shown: [MetaPreview]) -> some View {
        if list.isEmpty {
            if store.isRestoring {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            } else {
                noAddons
            }
        } else if failed && items.isEmpty {
            failedView
        } else if shown.isEmpty {
            if loading {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            } else if !searchTerm.isEmpty {
                ContentUnavailableView.search(text: searchTerm)
            } else {
                ContentUnavailableView("Nothing on right now", systemImage: kind == .tv ? "tv" : "sportscourt",
                                       description: Text("This list is empty. Pull down to refresh, or try another category."))
            }
        } else {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(shown) { item in
                    Button { picked = item } label: { LiveCard(item: item) }
                        .buttonStyle(PressableStyle())
                        .onAppear {
                            if item.id == shown.last?.id { Task { await loadMore(list: list) } }
                        }
                }
            }
            .padding(.horizontal, 16)
            if loading { ProgressView().frame(maxWidth: .infinity).padding(.top, 8) }
        }
    }

    private var noAddons: some View {
        ContentUnavailableView {
            Label(kind == .tv ? "No live TV add-ons" : "No sports add-ons",
                  systemImage: kind == .tv ? "tv" : "sportscourt")
        } description: {
            Text("Install a Stremio add-on that offers live TV channels or sports, and its catalogues show up here.")
        } actions: {
            NavigationLink("Manage add-ons") { AddonsSettingsView() }
                .buttonStyle(.bordered)
        }
    }

    private var failedView: some View {
        ContentUnavailableView {
            Label("Couldn't load this list", systemImage: "wifi.slash")
        } description: {
            Text("The add-on didn't answer. Check your connection, or reload it in Settings, Add-ons.")
        } actions: {
            Button("Try again") {
                Task {
                    await AddonClient.shared.clearCache()
                    let list = LiveSource.all(in: store.enabledInstalledAddons).filter { $0.kind == kind }
                    let source = currentSource(list)
                    let genreNow = effectiveGenre(source)
                    await reload(source: source, genre: genreNow, search: serverSearch(source))
                }
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: Loading

    private func reload(source: LiveSource?, genre: String?, search: String?) async {
        generation += 1
        let gen = generation
        guard let source else {
            items = []; failed = false; loading = false; exhausted = true
            return
        }
        loading = true; failed = false; exhausted = false
        do {
            let page = try await AddonClient.shared.catalog(addon: source.addon, catalog: source.catalog, skip: 0,
                                                            search: search, genre: genre)
            guard gen == generation else { return }
            items = Self.unique(page)
            exhausted = page.isEmpty || !source.supportsSkip
            loading = false
        } catch {
            guard gen == generation else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            items = []; failed = true; loading = false
        }
    }

    /// The next page, when the add-on pages with `skip`. Uses the same source, category and search as the list shown.
    private func loadMore(list: [LiveSource]) async {
        let source = currentSource(list)
        guard let source, source.supportsSkip, !loading, !exhausted, !items.isEmpty else { return }
        let gen = generation
        let genreNow = effectiveGenre(source)
        let search = serverSearch(source)
        loading = true
        do {
            let page = try await AddonClient.shared.catalog(addon: source.addon, catalog: source.catalog, skip: items.count,
                                                            search: search, genre: genreNow)
            guard gen == generation else { return }
            let fresh = Self.unique(page, excluding: Set(items.map(\.id)))
            items += fresh
            exhausted = fresh.isEmpty
            loading = false
        } catch {
            guard gen == generation else { return }
            exhausted = true       // stop asking: a failed page shouldn't loop
            loading = false
        }
    }

    private static func unique(_ list: [MetaPreview], excluding seen: Set<String> = []) -> [MetaPreview] {
        var ids = seen
        return list.filter { ids.insert($0.id).inserted }
    }
}

// MARK: - Chip

private struct LiveChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @Environment(ThemeStore.self) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.archivo(.subheadline, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? theme.onAccent : Color.primary)
                .background(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Card

/// A channel or match: artwork in a 16:9 tile, then its name and a line about it. Logos sit centred on the tile;
/// wide artwork fills it.
struct LiveCard: View {
    let item: MetaPreview

    private var art: (url: URL?, fill: Bool) {
        if let bg = item.background.flatMap({ URL(string: $0) }) { return (bg, true) }
        let flat = item.poster.flatMap { URL(string: $0) } ?? item.logo.flatMap { URL(string: $0) }
        return (flat, false)
    }

    private var subtitle: String? {
        if let info = item.releaseInfo?.trimmingCharacters(in: .whitespacesAndNewlines), !info.isEmpty { return info }
        if let d = item.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            return d.components(separatedBy: .newlines).first
        }
        return nil
    }

    var body: some View {
        let a = art
        VStack(alignment: .leading, spacing: 8) {
            Color.white.opacity(0.07)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay { LiveArt(url: a.url, fill: a.fill) }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.archivo(.subheadline, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let subtitle {
                    Text(subtitle)
                        .font(.archivo(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }
}

/// Artwork loaded through the shared image pipeline (downsampled, cached, cancelled when scrolled away).
private struct LiveArt: View {
    let url: URL?
    let fill: Bool
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    private var pixels: CGFloat { 360 * scale }

    var body: some View {
        let shown = url.flatMap { ImageMemory.get($0, maxPixel: pixels) } ?? image
        ZStack {
            if let shown {
                if fill {
                    Image(uiImage: shown).resizable().scaledToFill()
                } else {
                    Image(uiImage: shown).resizable().scaledToFit().padding(14)
                }
            } else {
                Image(systemName: "tv").font(.title2).foregroundStyle(.tertiary)
            }
        }
        .clipped()
        .task(id: url) {
            image = nil
            guard let url else { return }
            if let hit = ImageMemory.get(url, maxPixel: pixels) { image = hit; return }
            let img = await ImagePipeline.shared.image(for: url, maxPixel: pixels)
            guard !Task.isCancelled else { return }
            image = img
        }
    }
}

// MARK: - Stream picker

/// The streams the installed add-ons have for one channel or match. Answers appear as each add-on replies; a tap
/// hands a live `PlayRequest` back to the page, which opens the player once this sheet has closed.
struct LiveStreamSheet: View {
    let item: MetaPreview
    let onPlay: (PlayRequest) -> Void

    @Environment(AddonStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [StreamGroup] = []
    @State private var loading = true

    private struct StreamGroup: Identifiable {
        let addon: Addon
        let streams: [StreamItem]
        var id: String { addon.id }
    }

    var body: some View {
        NavigationStack {
            List {
                Section { header }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))

                if groups.isEmpty {
                    Section {
                        if loading {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Looking for streams…").foregroundStyle(.secondary)
                            }
                        } else {
                            Text("None of your add-ons has a playable stream for this right now. Live streams come and go, so it can be worth trying again later.")
                                .font(.archivo(.footnote))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(groups) { group in
                    Section(group.addon.manifest.name) {
                        ForEach(group.streams) { stream in row(group.addon, stream) }
                    }
                }
            }
            .navigationTitle("Streams")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } }
            }
        }
        .task { await load() }
        .coversPages()
        .presentationDetents([.medium, .large])
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            let art = item.background.flatMap { URL(string: $0) }
                ?? item.poster.flatMap { URL(string: $0) } ?? item.logo.flatMap { URL(string: $0) }
            Color.white.opacity(0.07)
                .frame(width: 112, height: 63)
                .overlay { LiveArt(url: art, fill: item.background != nil) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(.archivo(.headline)).lineLimit(2)
                if let d = item.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                    Text(d).font(.archivo(.caption)).foregroundStyle(.secondary).lineLimit(4)
                } else if let info = item.releaseInfo, !info.isEmpty {
                    Text(info).font(.archivo(.caption)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ addon: Addon, _ stream: StreamItem) -> some View {
        let text = Self.lines(stream)
        return Button { play(addon, stream) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(text.first ?? "Stream")
                        .font(.archivo(.subheadline, weight: .semibold))
                        .lineLimit(2)
                    if text.count > 1 {
                        Text(text.dropFirst().prefix(2).joined(separator: " · "))
                            .font(.archivo(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "play.fill").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The stream's name, title and description split into distinct lines.
    private static func lines(_ s: StreamItem) -> [String] {
        var seen = Set<String>()
        return [s.name, s.title, s.description].compactMap { $0 }
            .flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func play(_ addon: Addon, _ stream: StreamItem) {
        guard let target = stream.playTarget else { return }
        onPlay(PlayRequest(url: target.url, headers: stream.requestHeaders, item: item, key: item.id, imdb: item.id,
                           season: nil, episode: nil,
                           logo: item.logo.flatMap { URL(string: $0) }, thumb: item.backdropURL,
                           sourceAddonID: addon.id, sourceSignature: stream.signature,
                           p2p: target.p2p, isLive: true))
    }

    private func load() async {
        let addons = store.enabledInstalledAddons
        var raw: [(Addon, [StreamItem])] = []
        for await group in AddonClient.shared.streamUpdates(for: item.id, type: item.type, addons: addons) {
            guard !Task.isCancelled else { return }
            raw = AddonClient.ordered(raw + [group], by: addons)
            groups = raw.compactMap { pair -> StreamGroup? in
                let playable = pair.1.filter(\.isPlayable)
                return playable.isEmpty ? nil : StreamGroup(addon: pair.0, streams: playable)
            }
        }
        loading = false
    }
}
