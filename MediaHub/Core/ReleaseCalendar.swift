import Foundation
import Observation

/// Something from the library with a release date: an episode (or a same-day batch of them) or a movie.
struct Release: Identifiable, Hashable, Sendable {
    let item: MetaPreview
    /// Local calendar day at midnight.
    let date: Date
    var season: Int? = nil
    var episode: Int? = nil
    var episodeName: String? = nil
    /// Episodes of one season landing on the same day.
    var count = 1
    var id: String { "\(item.id)|\(season ?? 0)|\(Int(date.timeIntervalSinceReferenceDate))" }

    var detail: String {
        guard let season, let episode else { return "Movie premiere" }
        if count > 1 { return "Season \(season) · \(count) episodes" }
        return ["S\(season) E\(episode)", episodeName].compactMap { $0 }.joined(separator: " · ")
    }

    /// Whole days from today; negative once it is out.
    var daysAway: Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: date).day ?? 0
    }

    var countdown: String {
        switch daysAway {
        case ..<0: return "Out now"          // only if the page stays open past midnight
        case 0: return "Today!"
        case 1: return "Tomorrow"
        case 2...30: return "In \(daysAway) days"
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}

/// Release dates for the Library calendar. Kept in memory, and looked up again only when the tracked titles change,
/// the day changes, or the user pulls to refresh.
@MainActor @Observable
final class ReleaseCalendar {
    static let shared = ReleaseCalendar()
    private init() {}

    private(set) var releases: [Release] = []
    /// Wishlisted movies with no release date yet.
    private(set) var unscheduled: [MetaPreview] = []
    private(set) var isLoading = false
    @ObservationIgnored private var loadedKey = ""
    @ObservationIgnored private var generation = 0

    nonisolated static func key(shows: [MetaPreview], movies: [MetaPreview]) -> String {
        EpisodeItem.todayString + "|" + (shows + movies).map(\.id).sorted().joined(separator: ",")
    }

    func load(shows: [MetaPreview], movies: [MetaPreview], force: Bool = false) async {
        let key = Self.key(shows: shows, movies: movies)
        guard force || key != loadedKey else { return }
        generation += 1
        let mine = generation
        isLoading = true
        loadedKey = ""
        defer { if mine == generation { isLoading = false } }

        // Titles that left the library disappear at once; the rest stay on screen while they are looked up again.
        let titles = shows + movies
        let ids = Set(titles.map(\.id))
        releases.removeAll { !ids.contains($0.item.id) }
        unscheduled.removeAll { !ids.contains($0.id) }

        var failed = false
        // Results are published in small batches: one update per title redrew the whole calendar dozens of times a
        // second on a big library, right while it was being used.
        var gathered = releases
        var published: ContinuousClock.Instant?
        func publish() {
            releases = gathered.sorted { ($0.date, $0.item.name) < ($1.date, $1.item.name) }
            published = .now
        }
        await withTaskGroup(of: (MetaPreview, [Release]?).self) { group in
            var queue = titles.makeIterator()
            func addNext() {
                guard let item = queue.next() else { return }
                group.addTask { (item, await Self.fetch(item)) }
            }
            for _ in 0..<4 { addNext() }          // a few at a time, so a big library doesn't flood the network
            while let result = await group.next() {
                let (item, found) = result
                if Task.isCancelled || mine != generation { group.cancelAll(); return }
                addNext()
                guard let found else { failed = true; continue }
                gathered.removeAll { $0.item.id == item.id }
                gathered += found
                // The first dates show at once; after that, a few updates a second.
                if published.map({ $0.duration(to: .now) > .milliseconds(350) }) ?? !gathered.isEmpty { publish() }
                if unscheduled.contains(where: { $0.id == item.id }) { unscheduled.removeAll { $0.id == item.id } }
                if item.type != "series", found.isEmpty, await Self.isUndated(item) { unscheduled.append(item) }
            }
        }
        if mine == generation { publish() }
        if !Task.isCancelled, mine == generation, !failed { loadedKey = key }
    }

    private nonisolated static let isoDay: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private nonisolated static func day(_ text: String?) -> Date? {
        guard let text, !text.isEmpty, let date = isoDay.date(from: text) else { return nil }
        return Calendar.current.startOfDay(for: date)
    }

    private nonisolated static func isUndated(_ item: MetaPreview) async -> Bool {
        guard let d = await TMDBClient.shared.basicDetails(for: item.id, type: item.type) else { return false }
        return (d.releaseDate ?? "").isEmpty
    }

    /// nil when the lookup failed, so it is tried again next time.
    private nonisolated static func fetch(_ item: MetaPreview) async -> [Release]? {
        guard let details = await TMDBClient.shared.basicDetails(for: item.id, type: item.type) else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)

        if item.type != "series" {
            guard let date = day(details.releaseDate), date >= today else { return [] }
            return [Release(item: item, date: date)]
        }

        // Nothing coming for a show that finished long ago: skip the episode requests.
        if ["Ended", "Canceled"].contains(details.status ?? ""), let last = day(details.lastAirDate), last < today { return [] }
        // Only the newest season that has started, and any announced after it, can hold upcoming episodes.
        let seasons = (details.seasons ?? []).filter { $0.seasonNumber > 0 }
        let started = seasons.filter { (day($0.airDate) ?? .distantFuture) <= today }.map(\.seasonNumber).max() ?? 0

        var out: [Release] = []
        for season in seasons.map(\.seasonNumber).filter({ $0 >= started }).sorted().prefix(3) {
            let episodes = await TMDBClient.shared.episodes(for: item.id, type: item.type, season: season)
            var byDay: [Date: [TMDBClient.EpisodeInfo]] = [:]
            for e in episodes {
                if let date = day(e.airDate), date >= today { byDay[date, default: []].append(e) }
            }
            for (date, list) in byDay {
                guard let first = list.min(by: { $0.episodeNumber < $1.episodeNumber }) else { continue }
                out.append(Release(item: item, date: date, season: season, episode: first.episodeNumber,
                                   episodeName: first.name, count: list.count))
            }
        }
        return out
    }
}
