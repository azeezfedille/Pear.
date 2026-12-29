import SwiftUI
import CoreImage

struct DiscoverArt: View {
    let url: URL?
    @State private var image: UIImage?
    var body: some View {
        // As in `RemoteImage`: art already in memory is there from the first frame, with no hop and no pop-in.
        let shown = url.flatMap { ImageMemory.get($0, maxPixel: 780) } ?? image
        Color.secondary.opacity(0.15)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { if let shown { Image(uiImage: shown).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .task(id: url) {
                guard let url else { return }
                let loaded = await ImagePipeline.shared.image(for: url, maxPixel: 780)
                if !Task.isCancelled { image = loaded }
            }
    }
}

struct DiscoverPoster: View {
    let url: URL?
    var pixel: CGFloat = 400
    @State private var image: UIImage?
    var body: some View {
        let shown = url.flatMap { ImageMemory.get($0, maxPixel: pixel) } ?? image
        Color.secondary.opacity(0.15)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay { if let shown { Image(uiImage: shown).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: url) {
                guard let url else { return }
                let loaded = await ImagePipeline.shared.image(for: url, maxPixel: pixel)
                if !Task.isCancelled { image = loaded }
            }
    }
}

/// The zoomed, blurred poster behind Discover and its peek sheet. A new picture dissolves in over the old one: the
/// old one stays up while the next loads, so swiping never cuts or flashes.
///
/// The blur is baked once into a tiny bitmap. A live `.blur(radius: 70)` over a full-screen layer was filtered again
/// on every frame the page scrolled, under all of its glass cards.
struct AmbientPoster: View {
    let url: URL?
    /// Blur radius in screen points.
    private static let radius: CGFloat = 70
    private static let pixels: CGFloat = 144
    @State private var art: (url: URL, image: UIImage)?
    /// Width before zooming; it decides how strong the baked blur has to be.
    @State private var width: CGFloat = 0
    @State private var container: CGFloat = 0
    /// Three times, or more where the page is so wide that the picture's (now sharp) sides would show.
    private var zoom: CGFloat { width > 0 ? max(3, (container + 2 * Self.radius) / width) : 3 }
    private struct Key: Hashable { let url: URL?; let width: CGFloat }

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                ZStack {
                    if let art {
                        Image(uiImage: art.image).resizable().interpolation(.high).scaledToFill()
                            .id(art.url)
                            .transition(.opacity)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
            .scaleEffect(zoom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { container = $0 }
            .task(id: Key(url: url, width: width * zoom)) {
                guard width > 0, let url,
                      let source = await ImagePipeline.shared.image(for: url, maxPixel: Self.pixels),
                      let cg = source.cgImage else { return }
                let sigma = Self.radius * CGFloat(cg.width) / (width * zoom)
                let baked = await Task.detached(priority: .userInitiated) { Self.blurred(cg, sigma: sigma) }.value
                guard !Task.isCancelled, let baked else { return }
                withAnimation(.easeInOut(duration: 0.6)) { art = (url, UIImage(cgImage: baked)) }
            }
    }

    /// No working colour space, so it blurs in the same (gamma) space the live filter did and looks the same.
    private nonisolated static let context = CIContext(options: [.workingColorSpace: NSNull()])

    private nonisolated static func blurred(_ image: CGImage, sigma: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: input.extent)
        return context.createCGImage(output, from: input.extent)
    }
}

struct DiscoverFilterSheet: View {
    @Binding var filter: DiscoverFilter
    let genres: [TMDBClient.Genre]
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeStore.self) private var theme
    @Environment(ContentPrefs.self) private var contentPrefs
    @State private var name = ""
    /// Streaming availability is per country in TMDB, with no worldwide option: the US list is used for everyone.
    private static let region = "US"
    @State private var services: [TMDBClient.Provider]?
    @State private var fetching = true
    @AppStorage("discover.hideWatched") private var hideWatched = true

    private var languages: [String] {
        ["en", "ar", "fr", "es", "de", "it", "ja", "ko", "hi", "tr"]
            .filter { !contentPrefs.rules.hidesLanguage($0) || $0 == filter.language }
    }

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
                    if fetching { ProgressView() }
                    else if let services, !services.isEmpty { logos(services) }
                    else { Text(services == nil ? "Couldn’t load services." : "No services listed.").foregroundStyle(.secondary) }
                } header: { Text("Streaming on") } footer: {
                    Text("US services and availability. Data from JustWatch.")
                }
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
                        // Follows the content settings. A current choice stays listed so the picker can show it.
                        if !contentPrefs.rules.hiddenCategories.contains(.european) || filter.language == DiscoverFilter.europe {
                            Text("European (non-English)").tag(DiscoverFilter.europe)
                        }
                        ForEach(languages, id: \.self) {
                            Text(Locale.current.localizedString(forLanguageCode: $0) ?? $0).tag($0)
                        }
                    }
                }
                Section("Keep this mix") {
                    TextField("Name it", text: $name)
                    Button("Save filter") { onSave(name); dismiss() }.disabled(name.isEmpty)
                }
            }
            .task(id: filter.kind) {
                fetching = true
                let list = await TMDBClient.shared.providers(filter.kind, region: Self.region)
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
                    let on = filter.region == Self.region && filter.providers?.contains(s.id) == true
                    Button {
                        // A filter saved for another country starts over rather than mixing the two.
                        if filter.region != Self.region { filter.providers = nil }
                        filter.region = Self.region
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

/// A title at a glance: synopsis, critics against audience, cast, written reviews.
struct DiscoverPeek: View {
    let item: MetaPreview
    let onOpen: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(ThemeStore.self) private var theme
    @Environment(LocalLibrary.self) private var library
    @State private var details: TMDBClient.Details?
    @State private var scores: [MDBListClient.Rating] = []
    @State private var reviews: [TMDBClient.Review] = []
    @State private var critics: [ReviewQuote] = []
    @State private var imdbViewers: [ReviewQuote] = []
    @State private var trailer: URL?
    @State private var expanded: Set<String> = []

    /// Average out of 100 of the named sources.
    private func average(_ sources: [String: Double]) -> Int? {
        let v = scores.compactMap { r in r.score.flatMap { s in sources[r.label].map { s * $0 } } }
        return v.isEmpty ? nil : Int(v.reduce(0, +) / Double(v.count))
    }

    var body: some View {
        // Its own stack, so a cast member opens inside this sheet and Back returns to the preview.
        NavigationStack {
            page
                #if !os(macOS)
                .toolbar(.hidden, for: .navigationBar)
                #endif
                .shellDestinations()
        }
        // Pages pushed inside a sheet use the single-column layout, whatever the app behind it is using.
        .environment(\.wideLayout, false)
        .environment(\.sidebarInset, 0)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 640)
        #endif
        .task {
            async let d = TMDBClient.shared.cachedDetails(for: item.id, type: item.type)
            async let r = TMDBClient.shared.reviews(for: item.id, type: item.type)
            async let v = TMDBClient.shared.videos(for: item.id, type: item.type)
            details = await d; reviews = await r; trailer = await v.first?.watchURL
            if let tid = await TMDBClient.shared.tmdbIdentifier(for: item.id, type: item.type),
               let imdb = await TMDBClient.shared.imdbID(tmdb: tid, type: item.type) {
                async let s = MDBListClient.shared.ratings(imdb: imdb, type: item.type)
                async let c = IMDbReviewsClient.shared.critics(imdb: imdb)
                async let u = IMDbReviewsClient.shared.viewers(imdb: imdb)
                scores = await s; critics = await c; imdbViewers = await u
            }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 18) {
                DiscoverArt(url: ArtworkRotation.shared.url(for: item, role: .backdrop))
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text(item.name).font(.archivo(.largeTitle, weight: .heavy))
                        Text([item.releaseInfo, details?.minutes.map { "\($0) min" }, details?.genres?.first?.name].compactMap { $0 }.joined(separator: " · "))
                            .font(.archivo(.subheadline, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    actions

                    verdict
                    about
                }
                .multilineTextAlignment(.center).padding(.horizontal, 20)

                CastSection(item: item)

                reviewStrip("Critic reviews", critics)
                reviewStrip("Viewer reviews", viewers)
            }
            .padding(.bottom, 24)
        }
        .background {
            Color.clear.overlay { AmbientPoster(url: ArtworkRotation.shared.url(for: item, role: .poster)).opacity(0.35) }
                .clipped().ignoresSafeArea()
        }
    }

    /// TMDB's written reviews first, then IMDb's featured ones: many titles (shows especially) have few on TMDB.
    private var viewers: [ReviewQuote] {
        let tmdb = reviews.compactMap { review -> ReviewQuote? in
            let text = review.content.replacingOccurrences(of: "https?://\\S+", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count > 80 else { return nil }
            return ReviewQuote(id: review.id, author: review.author,
                               score: review.authorDetails?.rating.map { "★ \(Int($0))/10" }, text: text)
        }
        return Array((tmdb + imdbViewers).prefix(8))
    }

    private var actions: some View {
        let saved = library.entry(for: item.id) != nil
        return HStack(spacing: 10) {
            Button(action: onOpen) { Label("Watch", systemImage: "play.fill").frame(maxWidth: .infinity).foregroundStyle(theme.onAccent) }
                .pearGlassButton(prominent: true)
            if let trailer {
                Button { openURL(trailer) } label: { Image(systemName: "film").frame(width: 24, height: 24) }
                    .pearGlassButton().accessibilityLabel("Trailer")
            }
            Button {
                Haptics.tap()
                if saved { TitleActions.removeFromList(item, library: library) }
                else { library.set(item, status: .planToWatch) }
            } label: { Image(systemName: saved ? "bookmark.fill" : "bookmark").frame(width: 24, height: 24) }
            .pearGlassButton().accessibilityLabel(saved ? "Remove from Library" : "Add to Library")
        }
        .buttonBorderShape(.capsule).controlSize(.large).font(.archivo(.headline))
    }

    @ViewBuilder private var verdict: some View {
        let critics = average(["Rotten Tomatoes": 1, "Metacritic": 1])
        let audience = average(["IMDb": 10, "RT Audience": 1, "Letterboxd": 20, "Trakt": 1])
        if !scores.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                if let c = critics, let a = audience {
                    Text(abs(c - a) < 10 ? "Critics and viewers agree." : c > a ? "Critics like it more than viewers do." : "Viewers like it more than critics do.")
                        .font(.archivo(.headline, weight: .heavy))
                }
                HStack(spacing: 20) {
                    if let critics { score("Critics", critics) }
                    if let audience { score("Audience", audience) }
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(scores, id: \.label) { RatingBadge(rating: $0, flat: true) }
                    }
                    .pointerDragScroll()
                }
                .scrollIndicators(.hidden)
            }
            .multilineTextAlignment(.leading)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .pearGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let t = details?.tagline, !t.isEmpty { Text(t).font(.archivo(.headline)).italic() }
            Text(details?.overview ?? item.description ?? "").font(.archivo(.subheadline)).foregroundStyle(.secondary)
                .lineLimit(expanded.contains("overview") ? nil : 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .onTapGesture { if expanded.remove("overview") == nil { expanded.insert("overview") } }
    }

    @ViewBuilder private func reviewStrip(_ title: String, _ quotes: [ReviewQuote]) -> some View {
        if !quotes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.archivo(.title3, weight: .bold)).padding(.horizontal, 20)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(quotes) { q in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(q.text)
                                    .font(.archivo(.subheadline)).lineLimit(expanded.contains(q.id) ? nil : 5)
                                HStack(spacing: 8) {
                                    Text([q.author, q.score].compactMap { $0 }.joined(separator: " · "))
                                        .font(.archivo(.caption, weight: .bold)).foregroundStyle(theme.accent)
                                    Spacer(minLength: 0)
                                    if let url = q.url {
                                        Button { openURL(url) } label: {
                                            Image(systemName: "arrow.up.right").font(.caption.weight(.bold))
                                                .frame(width: 28, height: 28).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain).foregroundStyle(theme.accent)
                                        .accessibilityLabel("Read the full review")
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16).containerRelativeFrame(.horizontal) { w, _ in min(w * 0.82, 380) }
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .onTapGesture { if expanded.remove(q.id) == nil { expanded.insert(q.id) } }
                        }
                    }
                    .scrollTargetLayout().pointerDragScroll()
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            }
        }
    }

    private func score(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)%").font(.archivo(.largeTitle, weight: .heavy)).monospacedDigit()
            Text(title).font(.archivo(.caption, weight: .semibold)).foregroundStyle(.secondary)
            Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 5)
                .overlay {
                    GeometryReader { g in
                        Capsule().fill(theme.accent).frame(width: g.size.width * CGFloat(min(value, 100)) / 100)
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
