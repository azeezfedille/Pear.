import Foundation
import Observation

// MARK: - Per-title facts (genres, runtime, year, season sizes)

/// What the statistics need to know about a title. Fetched once from TMDB and kept on disk (ids never change).
struct TitleFacts: Codable, Sendable {
    var genres: [String] = []
    var runtime: Int? = nil              // minutes per episode, or of the movie
    var year: Int? = nil
    var seasons: [Int: Int] = [:]        // season number -> episode count (specials excluded)
    var totalEpisodes: Int? = nil
}

actor TitleFactsStore {
    static let shared = TitleFactsStore()
    private let key = "stats.titleFacts"
    private var cache: [String: TitleFacts]

    init() {
        if let d = UserDefaults.standard.data(forKey: "stats.titleFacts"),
           let v = try? JSONDecoder().decode([String: TitleFacts].self, from: d) { cache = v } else { cache = [:] }
    }

    func snapshot() -> [String: TitleFacts] { cache }

    /// Cached facts, else one TMDB request (not cached when it fails, so offline never poisons the store).
    func facts(for item: MetaPreview) async -> TitleFacts? {
        if let hit = cache[item.id] { return hit }
        guard let d = await TMDBClient.shared.basicDetails(for: item.id, type: item.type) else { return nil }
        var f = TitleFacts()
        f.genres = (d.genres ?? []).map(\.name)
        if let m = d.minutes, m > 0 { f.runtime = m }
        f.year = (d.firstAirDate ?? d.releaseDate).flatMap { Int($0.prefix(4)) }
        for s in d.seasons ?? [] where s.seasonNumber > 0 {
            if let c = s.episodeCount, c > 0 { f.seasons[s.seasonNumber] = c }
        }
        f.totalEpisodes = f.seasons.isEmpty ? d.numberOfEpisodes : f.seasons.values.reduce(0, +)
        cache[item.id] = f
        return f
    }

    func save() {
        if let d = try? JSONEncoder().encode(cache) { UserDefaults.standard.set(d, forKey: key) }
    }
}

// MARK: - Results

enum StatKind: String, CaseIterable, Identifiable {
    case all = "All", shows = "Shows", movies = "Movies"
    var id: String { rawValue }
    func includes(_ t: StatTitle) -> Bool {
        switch self {
        case .all: return true
        case .shows: return t.isSeries
        case .movies: return !t.isSeries
        }
    }
}

struct StatTitle: Identifiable, Sendable {
    enum Status { case watching, completed, planned }
    let id: String
    let item: MetaPreview
    var status: Status
    var episodes: Int            // shows: episodes seen. Movies: 0
    var minutes: Double          // time spent on it (episodes x runtime, or the movie)
    var facts: TitleFacts?
    var isSeries: Bool { item.type == "series" }
    var year: Int? { facts?.year ?? item.year }
}

struct ProfileStats: Sendable {
    enum HoursSource { case tracked, estimated, none }
    struct Share: Identifiable { let id: String; let percent: Double }
    struct DayPart: Identifiable { let id: String; let symbol: String; let range: String; let percent: Double }
    struct Era { let buckets: [Share]; let medianYear: Int?; let recentShare: Double }

    var titles: [StatTitle] = []
    var hourSeconds = Array(repeating: 0.0, count: 24)
    var hoursSource: HoursSource = .none
    var trackedSeconds = 0.0
    var trackedDailySeconds: Double?
    var earliest: Date?

    // MARK: Counts

    func count(_ s: StatTitle.Status, _ kind: StatKind = .all) -> Int {
        titles.filter { $0.status == s && kind.includes($0) }.count
    }
    var episodesSeen: Int { titles.reduce(0) { $0 + $1.episodes } }

    // MARK: Watch time

    func minutes(_ kind: StatKind) -> Double { titles.filter { kind.includes($0) }.reduce(0) { $0 + $1.minutes } }
    /// Library-based figure, raised to the tracked playback time if that is ever larger.
    var totalMinutes: Double { max(minutes(.all), trackedSeconds / 60) }

    /// Minutes per day, and whether it comes from tracked playback (last 30 days) or is estimated from the library.
    var averageDaily: (minutes: Double, tracked: Bool)? {
        if let t = trackedDailySeconds, t > 0 { return (t / 60, true) }
        guard let e = earliest else { return nil }
        let days = max(Date().timeIntervalSince(e) / 86_400, 7)
        let m = minutes(.all)
        return m > 0 ? (m / days, false) : nil
    }

    // MARK: Taste

    private var counted: [StatTitle] { titles.filter { $0.status != .planned && $0.minutes > 0 } }
    var hasGenreData: Bool { counted.contains { !($0.facts?.genres.isEmpty ?? true) } }

    func genreShares(_ kind: StatKind, top: Int = 6) -> [Share] {
        var w: [String: Double] = [:]
        for t in counted where kind.includes(t) {
            let g = t.facts?.genres ?? []
            guard !g.isEmpty else { continue }
            let part = t.minutes / Double(g.count)
            for n in g { w[n, default: 0] += part }
        }
        let total = w.values.reduce(0, +)
        guard total > 0 else { return [] }
        let sorted = w.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        var out = sorted.prefix(top).map { Share(id: $0.key, percent: $0.value / total * 100) }
        let rest = sorted.dropFirst(top).reduce(0) { $0 + $1.value }
        if rest > 0 { out.append(Share(id: "Other", percent: rest / total * 100)) }
        return out
    }

    func era(_ kind: StatKind) -> Era? {
        let rows: [(year: Int, w: Double)] = counted.filter { kind.includes($0) }.compactMap { t in t.year.map { (year: $0, w: t.minutes) } }
        let total = rows.reduce(0) { $0 + $1.w }
        guard total > 0 else { return nil }
        let labels = ["Before 1990", "1990s", "2000s", "2010s", "2020s"]
        var w = Array(repeating: 0.0, count: labels.count)
        for r in rows { w[r.year < 1990 ? 0 : min((r.year - 1990) / 10 + 1, 4)] += r.w }
        var acc = 0.0
        var median: Int?
        for r in rows.sorted(by: { $0.year < $1.year }) {
            acc += r.w
            if acc >= total / 2 { median = r.year; break }
        }
        let now = Calendar.current.component(.year, from: .now)
        let recent = rows.filter { $0.year >= now - 5 }.reduce(0) { $0 + $1.w } / total
        return Era(buckets: labels.indices.map { Share(id: labels[$0], percent: w[$0] / total * 100) },
                   medianYear: median, recentShare: recent)
    }

    // MARK: Time of day

    var peakHour: Int? {
        guard let m = hourSeconds.max(), m > 0 else { return nil }
        return hourSeconds.firstIndex(of: m)
    }

    var dayParts: [DayPart] {
        let total = hourSeconds.reduce(0, +)
        guard total > 0 else { return [] }
        func pct(_ hours: [Int]) -> Double { hours.reduce(0) { $0 + hourSeconds[$1] } / total * 100 }
        return [
            DayPart(id: "Morning", symbol: "sunrise.fill", range: "5 AM – 12 PM", percent: pct(Array(5..<12))),
            DayPart(id: "Afternoon", symbol: "sun.max.fill", range: "12 – 5 PM", percent: pct(Array(12..<17))),
            DayPart(id: "Evening", symbol: "sunset.fill", range: "5 – 10 PM", percent: pct(Array(17..<22))),
            DayPart(id: "Night", symbol: "moon.stars.fill", range: "10 PM – 5 AM", percent: pct([22, 23] + Array(0..<5))),
        ]
    }
}

// MARK: - Model

/// Builds the statistics from everything the profile knows: watch history (including titles that dropped off
/// Continue Watching), the local library or Simkl's library, manual "mark as watched" actions, and the playback log.
@MainActor @Observable
final class ProfileStatsModel {
    private(set) var stats = ProfileStats()
    private(set) var loading = false
    private(set) var done = 0
    private(set) var total = 0
    private(set) var loaded = false
    /// Counts refreshes, so one that has been replaced leaves the progress of its successor alone.
    @ObservationIgnored private var latest = 0

    /// Reads the stores on the main actor, then merges and counts in the background.
    func refresh(history: WatchHistory, library: LocalLibrary, simkl: SimklStore, log: WatchLog, includeSimkl: Bool = true) async {
        latest += 1
        let run = latest
        loading = true
        total = 0
        done = 0
        defer {
            if run == latest {
                loading = false; total = 0; done = 0
                if !Task.isCancelled { loaded = true }
            }
        }
        // A profile that uses its own library doesn't mix Simkl's lists into its statistics.
        let input = Input(history: history.allEntries, library: library.entries,
                          simklLists: includeSimkl ? simkl.library : [], episodeCounts: simkl.episodeCounts,
                          trackedSeconds: log.totalSeconds, trackedDailySeconds: log.averageDailySeconds(),
                          hourTotals: log.hourTotals)
        var facts = await TitleFactsStore.shared.snapshot()
        let (drafts, first) = await Self.background { [facts] () -> ([Draft], ProfileStats) in
            let drafts = Self.drafts(input)
            return (drafts, Self.makeStats(drafts: drafts, facts: facts, input: input))
        }
        guard !Task.isCancelled else { return }
        stats = first

        guard TMDBClient.shared.hasKey else { return }
        // Only titles that count need facts; plan-to-watch ones never feed the statistics.
        let pending = first.titles.filter { $0.status != .planned && $0.facts == nil }.map(\.item)
        guard !pending.isEmpty else { return }
        total = pending.count
        let clock = ContinuousClock()
        var rebuilt = clock.now
        var i = 0
        while i < pending.count, !Task.isCancelled {
            let chunk = Array(pending[i..<min(i + 4, pending.count)])
            await withTaskGroup(of: (String, TitleFacts?).self) { group in
                for item in chunk { group.addTask { (item.id, await TitleFactsStore.shared.facts(for: item)) } }
                for await (id, f) in group { if let f { facts[id] = f } }
            }
            i += chunk.count
            guard !Task.isCancelled else { break }
            done = i
            // The counter moves with every chunk; the statistics are rebuilt at most once a second, and at the end.
            guard i == pending.count || clock.now - rebuilt >= .seconds(1) else { continue }
            let next = await Self.background { [facts] in Self.makeStats(drafts: drafts, facts: facts, input: input) }
            guard !Task.isCancelled else { break }
            stats = next
            rebuilt = clock.now
        }
        await TitleFactsStore.shared.save()
    }

    private nonisolated static func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated, operation: work).value
    }

    // MARK: Merging the sources

    /// What the statistics are built from, copied out of the stores.
    private struct Input: Sendable {
        let history: [WatchHistory.Entry]
        let library: [LocalLibrary.Entry]
        let simklLists: [CatalogRow]
        let episodeCounts: [String: SimklEpisodeCount]
        let trackedSeconds: Double
        let trackedDailySeconds: Double?
        let hourTotals: [Double]
    }

    private struct Draft: Sendable {
        var item: MetaPreview
        var ids: Set<String>
        var history: WatchHistory.Entry? = nil
        var local: LocalLibrary.Status? = nil
        var simkl: String? = nil                    // "watching" | "completed" | "plantowatch"
        var count: SimklEpisodeCount? = nil
        var added: Date? = nil
    }

    /// One draft per title, however many sources know it (and whichever id they use: IMDb, TMDB or the saved alias).
    private nonisolated static func drafts(_ input: Input) -> [Draft] {
        /// An id or a lowercased name, kept apart for movies and shows.
        struct Key: Hashable { let type: String; let value: String }
        var out: [Draft] = []
        var byID: [Key: Int] = [:]              // the earliest draft that has each id
        var byName: [Key: [Int]] = [:]          // drafts under the name they were created with, earliest first
        func slot(_ item: MetaPreview, extra: [String] = []) -> Int {
            let ids = Set([item.id] + extra)
            let name = Key(type: item.type, value: item.name.lowercased())
            let year = item.year
            let sameID = ids.compactMap { byID[Key(type: item.type, value: $0)] }.min()
            let sameName = byName[name]?.first { year == nil || out[$0].item.year == nil || out[$0].item.year == year }
            let i: Int
            if let found = [sameID, sameName].compactMap({ $0 }).min() {
                i = found
                out[i].ids.formUnion(ids)
            } else {
                i = out.count
                out.append(Draft(item: item, ids: ids))
                byName[name, default: []].append(i)
            }
            for id in ids {
                let key = Key(type: item.type, value: id)
                byID[key] = min(byID[key] ?? i, i)
            }
            return i
        }
        for e in input.history {
            let i = slot(e.item)
            if let h = out[i].history, h.updated >= e.updated { continue }
            out[i].history = e
        }
        for e in input.library {
            let i = slot(e.item, extra: e.alias.map { [$0] } ?? [])
            if out[i].local != .watched { out[i].local = e.status }
            out[i].added = e.added
        }
        for row in input.simklLists where row.id.hasPrefix("simkl-") {
            let status = String(row.id.dropFirst("simkl-".count))
            for item in row.items {
                let i = slot(item)
                out[i].simkl = status
                out[i].count = input.episodeCounts[item.id]
            }
        }
        return out
    }

    // MARK: Counting

    /// Episodes covered by "watched through Season s, episode e" (the app's marker means everything up to there).
    private nonisolated static func through(season s: Int, episode e: Int, facts f: TitleFacts?) -> Int {
        guard s >= 1, e >= 0 else { return 0 }
        var n = 0
        if let f, !f.seasons.isEmpty {
            let avg = max(f.seasons.values.reduce(0, +) / f.seasons.count, 1)
            for k in 1..<s { n += f.seasons[k] ?? avg }
            n += min(e, f.seasons[s] ?? e)            // clamps "episode 99" / "whole-show" markers to the season's size
        } else {
            n = (s - 1) * 10 + min(e, 30)             // no season data (no TMDB key): assume 10 per season
        }
        if let t = f?.totalEpisodes, t > 0 { n = min(n, t) }
        return max(n, 0)
    }

    private nonisolated static func runtime(_ f: TitleFacts?, series: Bool) -> Double {
        if let r = f?.runtime, r > 0 { return Double(r) }
        if series { return (f?.genres.contains("Animation") ?? false) ? 24 : 42 }
        return 105
    }

    private nonisolated static func build(_ drafts: [Draft], facts: [String: TitleFacts]) -> [StatTitle] {
        var out: [StatTitle] = []
        for d in drafts {
            let f = facts[d.item.id] ?? d.ids.compactMap { facts[$0] }.first
            let isSeries = d.item.type == "series"
            let h = d.history
            let simklWatched = d.count?.watched ?? 0

            var through = 0
            if isSeries, let h {
                if let w = h.watchedThrough { through = Self.through(season: w.season, episode: w.episode, facts: f) }
                else if let se = h.seasonEpisode { through = Self.through(season: se.season, episode: se.episode - 1, facts: f) }
            }
            through = max(through, simklWatched)

            var status: StatTitle.Status?
            if d.local == .watched || d.simkl == "completed" {
                status = .completed
            } else if isSeries {
                if let t = f?.totalEpisodes, t > 0, through >= t { status = .completed }
                else if through > 0 || (h?.position ?? 0) > 30 || d.simkl == "watching" { status = .watching }
            } else {
                if h?.isTitleWatched == true { status = .completed }
                else if (h?.position ?? 0) > 30 || d.simkl == "watching" { status = .watching }
            }
            if status == nil, d.local == .planToWatch || d.simkl == "plantowatch" { status = .planned }
            guard let status else { continue }

            var episodes = 0
            var minutes = 0.0
            let rt = runtime(f, series: isSeries)
            if status != .planned {
                if isSeries {
                    episodes = through
                    if status == .completed { episodes = max(episodes, f?.totalEpisodes ?? 0, 1) }
                    if let t = f?.totalEpisodes, t > 0 { episodes = min(episodes, t) }
                    minutes = Double(episodes) * rt
                    if let h, !h.isFinished, h.position > 30 { minutes += min(h.position / 60, rt * 1.5) }
                } else if status == .completed {
                    // A real playback gives the true runtime; otherwise TMDB's.
                    minutes = f?.runtime != nil ? rt : ((h?.duration ?? 0) > 1200 ? (h?.duration ?? 0) / 60 : rt)
                } else if let h {
                    minutes = min(h.position / 60, rt)
                }
            }
            out.append(StatTitle(id: d.item.id, item: d.item, status: status, episodes: episodes, minutes: minutes, facts: f))
        }
        return out
    }

    private nonisolated static func makeStats(drafts: [Draft], facts: [String: TitleFacts], input: Input) -> ProfileStats {
        var s = ProfileStats()
        s.titles = build(drafts, facts: facts)
        s.trackedSeconds = input.trackedSeconds
        s.trackedDailySeconds = input.trackedDailySeconds
        let tracked = input.hourTotals
        if tracked.reduce(0, +) >= 1800 {
            s.hourSeconds = tracked
            s.hoursSource = .tracked
        } else {
            // Not enough playback logged yet: use when each title was last watched, one vote per title.
            var est = Array(repeating: 0.0, count: 24)
            for e in input.history { est[Calendar.current.component(.hour, from: e.updated)] += 1 }
            if est.reduce(0, +) > 0 { s.hourSeconds = est; s.hoursSource = .estimated }
        }
        s.earliest = drafts.compactMap { [$0.history?.updated, $0.added].compactMap { $0 }.min() }.min()
        return s
    }
}
