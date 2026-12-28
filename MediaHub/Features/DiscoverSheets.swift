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
    @State private var image: UIImage?
    var body: some View {
        Color.secondary.opacity(0.15)
            .frame(width: 84, height: 126)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .task(id: url) { if let url { image = await ImagePipeline.shared.image(for: url, maxPixel: 400) } }
    }
}

struct DiscoverFilterSheet: View {
    @Binding var filter: DiscoverFilter
    let genres: [TMDBClient.Genre]
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Sort by", selection: $filter.sort) { ForEach(DiscoverSort.allCases) { Text($0.rawValue).tag($0.rawValue) } }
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
                Section("Genres (any of)") {
                    ForEach(genres) { g in
                        Button {
                            if filter.genres.remove(g.id) == nil { filter.genres.insert(g.id) }
                        } label: {
                            HStack { Text(g.name).foregroundStyle(.primary); Spacer(); if filter.genres.contains(g.id) { Image(systemName: "checkmark") } }
                        }
                    }
                }
                Section("Keep this mix") {
                    TextField("Name it", text: $name)
                    Button("Save filter") { onSave(name); dismiss() }.disabled(name.isEmpty)
                }
            }
            .navigationTitle("Tune Discover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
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
                DiscoverArt(url: item.backdropURL)
                Text(item.name).font(.archivo(.title, weight: .bold))
                if let t = details?.tagline, !t.isEmpty { Text(t).italic().foregroundStyle(.secondary) }
                Text(facts).font(.archivo(.footnote)).foregroundStyle(.secondary)
                HStack {
                    Button(action: onOpen) { Label("Watch", systemImage: "play.fill").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                    if let trailer { Button("Trailer") { openURL(trailer) }.buttonStyle(.bordered) }
                }
                Text(details?.overview ?? item.description ?? "")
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
                if !reviews.isEmpty { Text("What viewers wrote").font(.archivo(.headline)) }
                ForEach(reviews) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.author + (r.authorDetails?.rating.map { " · ★ \(Int($0))/10" } ?? "")).font(.archivo(.footnote, weight: .bold))
                        Text(r.content).font(.archivo(.footnote)).lineLimit(expanded.contains(r.id) ? nil : 4)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                    .onTapGesture { if expanded.remove(r.id) == nil { expanded.insert(r.id) } }
                }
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
