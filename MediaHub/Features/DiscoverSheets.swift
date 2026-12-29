import SwiftUI

struct DiscoverArt: View {
    let url: URL?
    @State private var image: UIImage?
    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .task(id: url) { if let url { image = await ImagePipeline.shared.image(for: url, maxPixel: 780) } }
    }
}

struct DiscoverPoster: View {
    let url: URL?
    var pixel: CGFloat = 400
    @State private var image: UIImage?
    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: url) { if let url { image = await ImagePipeline.shared.image(for: url, maxPixel: pixel) } }
    }
}

struct DiscoverFilterSheet: View {
    @Binding var filter: DiscoverFilter
    let genres: [TMDBClient.Genre]
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeStore.self) private var theme
    @State private var name = ""
    @AppStorage("discover.region") private var homeRegion = Locale.current.region?.identifier ?? "US"
    @State private var services: [TMDBClient.Provider]?
    @State private var fetching = true
    private var region: String { filter.region ?? homeRegion }
    private static let regions: [(code: String, name: String)] = Locale.Region.isoRegions.map(\.identifier)
        .filter { $0.count == 2 }
        .map { ($0, Locale.current.localizedString(forRegionCode: $0) ?? $0) }
        .sorted { $0.name < $1.name }
    @AppStorage("discover.hideWatched") private var hideWatched = true

    private static let vibes = ["heist", "time travel", "revenge", "survival", "dystopia", "coming of age", "serial killer",
                                "based on true story", "small town", "space", "martial arts", "friendship"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Genres: tap to include, again to exclude") {
                    chips(genres.map { g in
                        let out = filter.excluded?.contains(g.id) == true
                        return (g.name, filter.genres.contains(g.id), out, {
                            if filter.genres.remove(g.id) != nil { filter.excluded = (filter.excluded ?? []).union([g.id]) }
                            else if out { filter.excluded?.remove(g.id) }
                            else { filter.genres.insert(g.id) }
                            return
                        })
                    })
                }
                Section {
                    Picker("Country", selection: Binding(get: { region }, set: {
                        homeRegion = $0; filter.providers = nil; filter.region = nil
                    })) { ForEach(Self.regions, id: \.code) { Text($0.name).tag($0.code) } }
                    if fetching { ProgressView() }
                    else if let services, !services.isEmpty { logos(services) }
                    else { Text(services == nil ? "Couldn’t load services." : "No services listed for this country.").foregroundStyle(.secondary) }
                } header: { Text("Streaming on") } footer: { Text("Availability data from JustWatch.") }
                Section("Vibes") {
                    chips(Self.vibes.map { v in
                        (v.capitalized, filter.vibes?.contains(v) == true, false, {
                            filter.vibes = (filter.vibes ?? []).symmetricDifference([v])
                        })
                    })
                }
                Section {
                    Toggle("Hide watched", isOn: $hideWatched)
                    Toggle("Hidden gems only", isOn: Binding(get: { filter.gems == true }, set: { filter.gems = $0 ? true : nil }))
                    Picker("Sort by", selection: $filter.sort) { ForEach(DiscoverSort.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                        .disabled(filter.gems == true)
                    Picker("Era", selection: $filter.decade) {
                        Text("Any").tag(0)
                        ForEach(Array(stride(from: 2020, through: 1950, by: -10)), id: \.self) { Text("\(String($0))s").tag($0) }
                    }
                    Picker("Minimum score", selection: $filter.minRating) {
                        Text("Any").tag(0); ForEach([5, 6, 7, 8], id: \.self) { Text("\($0)+").tag($0) }
                    }
                    Picker("Time you have", selection: $filter.maxMinutes) {
                        Text("Any").tag(0); ForEach([30, 60, 90, 120, 150], id: \.self) { Text("Under \($0) min").tag($0) }
                    }
                    Picker("Language", selection: $filter.language) {
                        Text("Any").tag("")
                        ForEach(["en", "ar", "fr", "es", "de", "it", "ja", "ko", "hi", "tr"], id: \.self) {
                            Text(Locale.current.localizedString(forLanguageCode: $0) ?? $0).tag($0)
                        }
                    }
                }
                Section("Keep this mix") {
                    TextField("Name it", text: $name)
                    Button("Save filter") { onSave(name); dismiss() }.disabled(name.isEmpty)
                }
            }
            .task(id: region + filter.kind) {
                fetching = true
                let list = await TMDBClient.shared.providers(filter.kind, region: region)
                guard !Task.isCancelled else { return }
                services = list; fetching = false
            }
            // An emptied set must read as "no filter", or Explore stays in filtered mode.
            .onChange(of: filter) {
                if filter.excluded?.isEmpty == true { filter.excluded = nil }
                if filter.vibes?.isEmpty == true { filter.vibes = nil }
                if filter.providers?.isEmpty == true { filter.providers = nil; filter.region = nil }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func logos(_ list: [TMDBClient.Provider]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(list) { s in
                    let on = filter.providers?.contains(s.id) == true
                    Button {
                        filter.region = region
                        filter.providers = (filter.providers ?? []).symmetricDifference([s.id])
                    } label: {
                        RemoteImage(url: s.logo, size: 52)
                            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(3).overlay { RoundedRectangle(cornerRadius: 15).stroke(on ? theme.accent : .clear, lineWidth: 3) }
                    }
                    .buttonStyle(.plain).help(s.providerName)
                    .accessibilityLabel(s.providerName).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .frame(height: 64).pointerDragScroll()
        }
        .scrollIndicators(.hidden)
    }

    private func chips(_ list: [(String, Bool, Bool, () -> Void)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 8)], spacing: 8) {
            ForEach(list, id: \.0) { c in
                let (title, on, out, tap) = c
                Button(action: tap) {
                    Text(title).font(.archivo(.footnote, weight: .semibold)).strikethrough(out)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity).padding(.vertical, 9)
                        .background(on ? theme.accent : out ? Color.red.opacity(0.3) : Color.secondary.opacity(0.18), in: Capsule())
                        .foregroundStyle(on ? theme.onAccent : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A title at a glance: synopsis, critics against audience, written reviews.
struct DiscoverPeek: View {
    let item: MetaPreview
    let onOpen: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var details: TMDBClient.Details?
    @State private var scores: [MDBListClient.Rating] = []
    @State private var reviews: [TMDBClient.Review] = []
    @State private var trailer: URL?
    @State private var expanded: Set<String> = []

    /// Average out of 100 of the named sources.
    private func average(_ sources: [String: Double]) -> Int? {
        let v = scores.compactMap { r in r.score.flatMap { s in sources[r.label].map { s * $0 } } }
        return v.isEmpty ? nil : Int(v.reduce(0, +) / Double(v.count))
    }

    var body: some View {
        let critics = average(["Rotten Tomatoes": 1, "Metacritic": 1])
        let audience = average(["IMDb": 10, "RT Audience": 1, "Letterboxd": 20, "Trakt": 1])
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DiscoverArt(url: ArtworkRotation.shared.url(for: item, role: .backdrop))
                Text(item.name).font(.archivo(.title, weight: .bold))
                if let t = details?.tagline, !t.isEmpty { Text(t).italic().foregroundStyle(.secondary) }
                Text(facts).font(.archivo(.footnote)).foregroundStyle(.secondary)
                HStack {
                    Button(action: onOpen) { Label("Watch", systemImage: "play.fill").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                    if let trailer { Button("Trailer") { openURL(trailer) }.buttonStyle(.bordered) }
                }
                Text(details?.overview ?? item.description ?? "").lineLimit(expanded.contains("overview") ? nil : 3)
                    .onTapGesture { if expanded.remove("overview") == nil { expanded.insert("overview") } }
                if critics != nil || audience != nil {
                    Text("The verdict").font(.archivo(.headline))
                    if let critics { meter("Critics", critics) }
                    if let audience { meter("Audience", audience) }
                    if let c = critics, let a = audience {
                        Text(abs(c - a) < 10 ? "Critics and viewers agree." : c > a ? "Critics like it more than viewers do." : "A crowd favourite that critics rate lower.")
                            .font(.archivo(.footnote, weight: .semibold))
                    }
                    Text(scores.map { "\($0.label) \($0.text)" }.joined(separator: " · ")).font(.archivo(.caption)).foregroundStyle(.secondary)
                }
                if !reviews.isEmpty { DisclosureGroup("What viewers wrote") { ForEach(reviews) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.author + (r.authorDetails?.rating.map { " · ★ \(Int($0))/10" } ?? "")).font(.archivo(.footnote, weight: .bold))
                        Text(r.content).font(.archivo(.footnote)).lineLimit(expanded.contains(r.id) ? nil : 4)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                    .onTapGesture { if expanded.remove(r.id) == nil { expanded.insert(r.id) } }
                } } }
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            async let d = TMDBClient.shared.cachedDetails(for: item.id, type: item.type)
            async let r = TMDBClient.shared.reviews(for: item.id, type: item.type)
            async let v = TMDBClient.shared.videos(for: item.id, type: item.type)
            details = await d; reviews = await r; trailer = await v.first?.watchURL
            if let tid = await TMDBClient.shared.tmdbIdentifier(for: item.id, type: item.type),
               let imdb = await TMDBClient.shared.imdbID(tmdb: tid, type: item.type) {
                scores = await MDBListClient.shared.ratings(imdb: imdb, type: item.type)
            }
        }
    }

    private var facts: String {
        var p = [item.releaseInfo, details?.minutes.map { "\($0) min" }, details?.genres?.map(\.name).joined(separator: ", ")].compactMap { $0 }
        if let cast = details?.credits?.cast, !cast.isEmpty { p.append("With " + cast.prefix(3).map(\.name).joined(separator: ", ")) }
        return p.joined(separator: " · ")
    }

    private func meter(_ title: String, _ value: Int) -> some View {
        ProgressView(value: Double(min(value, 100)), total: 100) { Text("\(title) \(value)%").font(.archivo(.caption, weight: .bold)) }
    }
}
