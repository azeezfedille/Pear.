import SwiftUI

/// The whole film series a movie belongs to, in release order, as episode-style cards with the watched ones ticked.
struct FranchiseSection<CurrentActions: View>: View {
    /// The film whose page this is.
    let item: MetaPreview
    let collectionID: Int
    /// Tapping this film's own card plays it; every other card opens that film's page.
    let onPlay: () -> Void
    /// Extra menu entries for this film's card (sources, downloads), which only its own page can offer.
    @ViewBuilder let currentActions: () -> CurrentActions

    @Environment(WatchHistory.self) private var history
    @Environment(LocalLibrary.self) private var library
    @Environment(SimklStore.self) private var simkl
    @Environment(LibraryPrefs.self) private var prefs
    @Environment(ContentPrefs.self) private var contentPrefs
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.wideLayout) private var wide

    @State private var franchise: Franchise?
    @State private var currentTMDB: Int?
    /// Films are listed by TMDB id, but history and downloads may hold them under their IMDb id.
    @State private var imdbIDs: [Int: String] = [:]
    @State private var runtimes: [Int: Int] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let franchise, franchise.films.count > 1 {
                let watched = Set(franchise.films.filter { isWatched($0) }.map(\.id))
                HStack(alignment: .firstTextBaseline) {
                    Text(franchise.name).font(.archivo(.title3, weight: .bold)).lineLimit(2)
                    Spacer()
                    Text("\(watched.count) of \(franchise.films.count) watched")
                        .font(.archivo(.subheadline)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                carousel(franchise.films, watched: watched)
            }
        }
        .task(id: collectionID) { await load() }
    }

    private func carousel(_ films: [Franchise.Film], watched: Set<Int>) -> some View {
        // Up next is the first released film after the furthest one you've seen.
        let furthest = films.last { watched.contains($0.id) }?.number
        let next = furthest.flatMap { n in
            films.first { $0.number > n && !$0.date.isEmpty && $0.date <= EpisodeItem.todayString }?.id
        }
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(films) { film in
                        card(film, in: films, watched: watched.contains(film.id), upNext: film.id == next).id(film.id)
                    }
                }
                .scrollTargetLayout()
                .pointerDragScroll()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .reportsRowDrag(id: "detail-franchise")
            .onChange(of: currentTMDB, initial: true) { _, id in
                if let id, id != films.first?.id { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func card(_ film: Franchise.Film, in films: [Franchise.Film], watched: Bool, upNext: Bool) -> some View {
        let current = film.tmdb == currentTMDB
        let ep = EpisodeItem(id: film.number, name: film.item.name, overview: film.item.description,
                             image: film.item.backdropURL ?? film.item.posterURL, rating: film.rating,
                             runtime: runtimes[film.tmdb], airDate: film.date.isEmpty ? nil : film.date, votes: film.votes)
        let download = downloadIDs(film).lazy.compactMap { downloads.record(imdb: $0, season: nil, episode: nil) }.first
        return EpisodeCard(ep: ep, selected: current, watched: watched, upNext: !watched && upNext, download: download,
                           isFilm: true, current: current, link: current ? nil : film.item, onTap: onPlay) {
            if current {
                currentActions()
            } else {
                NavigationLink(value: film.item) { Label("Details", systemImage: "info.circle") }
            }
            if watched {
                Button("Unmark as Watched", systemImage: "circle", role: .destructive) { Haptics.tap(); unmark(film) }
            } else {
                Button("Mark as Watched", systemImage: "checkmark.circle") { Haptics.tap(); mark(film) }
            }
            if film.number > 1 {
                Button("Mark Films Until Here as Watched", systemImage: "checkmark.circle.fill") {
                    Haptics.tap()
                    for f in films where f.number <= film.number && !isWatched(f)
                        && (f.id == film.id || (!f.date.isEmpty && f.date <= EpisodeItem.todayString)) {
                        mark(f)
                    }
                }
            }
        }
        // Runtimes aren't part of the collection list, so each card asks for its own once it is on screen.
        .task {
            guard runtimes[film.tmdb] == nil,
                  let m = await TMDBClient.shared.cachedDetails(for: film.item.id, type: "movie")?.minutes, m > 0
            else { return }
            runtimes[film.tmdb] = m
        }
    }

    // MARK: Watched state

    /// Every id this film may be saved under.
    private func ids(_ film: Franchise.Film) -> [String] {
        var out = [film.item.id]
        if film.tmdb == currentTMDB { out.append(item.id) }
        if let imdb = imdbIDs[film.tmdb] { out.append(imdb) }
        return out
    }

    private func downloadIDs(_ film: Franchise.Film) -> [String] { ids(film).filter { !$0.hasPrefix("tmdb:") } }

    private func isWatched(_ film: Franchise.Film) -> Bool {
        let all = ids(film)
        let entries = all.compactMap { history.entry(for: $0) }
        if entries.contains(where: \.isTitleWatched) { return true }
        if entries.contains(where: { $0.done == false }) { return false }       // unmarked by hand
        if all.contains(where: { library.entry(for: $0)?.status == .watched }) { return true }
        guard prefs.usesSimkl(simkl) else { return false }
        return simkl.library.first { $0.id == "simkl-completed" }?.items.contains { all.contains($0.id) } ?? false
    }

    private func mark(_ film: Franchise.Film) {
        let all = ids(film)
        // Reuses the record the film already has, so it isn't listed twice under two ids.
        let target = all.lazy.compactMap { history.entry(for: $0)?.item }.first
            ?? (film.tmdb == currentTMDB ? item : film.item)
        withAnimation {
            TitleActions.markWatched(target, history: history)
            if let e = all.lazy.compactMap({ library.entry(for: $0) }).first, e.status != .watched {
                library.set(e.item, status: .watched)
            }
        }
    }

    private func unmark(_ film: Franchise.Film) {
        let all = ids(film)
        withAnimation {
            for id in all { history.unmarkWatched(id) }
            if let e = all.lazy.compactMap({ library.entry(for: $0) }).first, e.status == .watched {
                library.set(e.item, status: .planToWatch)
            }
        }
    }

    // MARK: Loading

    private func load() async {
        guard var found = await TMDBClient.shared.franchise(collectionID) else { return }
        let mine = await TMDBClient.shared.tmdbIdentifier(for: item.id, type: item.type)
        let allowed = Set(await TitleClassifier.shared.filter(found.films.map(\.item), rules: contentPrefs.rules).map(\.id))
        found.films = found.films.filter { allowed.contains($0.item.id) || $0.tmdb == mine }
        guard !Task.isCancelled else { return }
        franchise = found
        currentTMDB = mine
        // Permanent facts that TMDBClient keeps on disk, so this costs requests only the first time.
        await withTaskGroup(of: (Int, String?).self) { group in
            for film in found.films {
                group.addTask { (film.tmdb, await TMDBClient.shared.imdbID(tmdb: film.tmdb, type: "movie")) }
            }
            for await (tmdb, imdb) in group where imdb != nil { imdbIDs[tmdb] = imdb }
        }
    }
}
