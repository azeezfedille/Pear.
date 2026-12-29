import Foundation

/// "Previously on…": which episodes a recap covers, and when one is offered by itself.
struct RecapEpisode: Identifiable, Sendable {
    let season: Int
    let episode: EpisodeItem
    var id: String { "\(season):\(episode.id)" }
}

struct Recap: Identifiable {
    let id = UUID()
    /// Oldest first, the way a show plays its own recap.
    let episodes: [RecapEpisode]
    /// The episode the recap leads into.
    let season: Int
    let episode: Int
    let canPlay: Bool

    /// How many episodes a recap goes back.
    private static let length = 3

    /// Days away from a show before the recap comes up by itself; 0 = never (the episode card menu still has it).
    static let daysKey = "recap.afterDays"
    static let defaultDays = 7
    static var days: Int { UserDefaults.standard.object(forKey: daysKey) as? Int ?? defaultDays }

    /// Last episode a recap leading into `season`/`episode` may cover: the one before it, but never past what has been
    /// watched, so a recap can't spoil anything.
    static func boundary(before season: Int, _ episode: Int,
                         watched: (season: Int, episode: Int)) -> (season: Int, episode: Int) {
        (season, episode - 1) < (watched.season, watched.episode) ? (season, episode - 1) : watched
    }

    /// Up to three episodes ending at `last`, reaching back into earlier seasons when the current one has just started.
    static func episodes(for item: MetaPreview, upTo last: (season: Int, episode: Int)) async -> [RecapEpisode] {
        var out: [RecapEpisode] = []
        var season = last.season
        while season >= 1, out.count < length {
            let list = await EpisodeLoader.load(itemID: item.id, type: item.type, season: season) {
                await SourceResolver.stremioID(for: item)
            }
            guard !list.isEmpty else { break }
            let watched = list
                .filter { !$0.isUpcoming && (season < last.season || $0.id <= last.episode) }
                .sorted { $0.id < $1.id }
            out.insert(contentsOf: watched.suffix(length - out.count).map { RecapEpisode(season: season, episode: $0) },
                       at: 0)
            season -= 1
        }
        return out
    }

    /// The first sentence or two of an episode summary: enough to jog the memory without becoming homework.
    static func short(_ overview: String) -> String {
        var out = ""
        overview.enumerateSubstrings(in: overview.startIndex..., options: .bySentences) { sentence, _, _, stop in
            guard let sentence else { return }
            if !out.isEmpty, out.count + sentence.count > 240 { stop = true; return }
            out += sentence
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? overview : trimmed
    }

    // MARK: One automatic recap per absence

    private static var shownKey: String { ProfileKeys.scoped("recap.shown", ProfileKeys.activeID) }

    /// True when the show has been left alone long enough and this absence hasn't had its recap yet.
    static func isDue(_ entry: WatchHistory.Entry) -> Bool {
        guard days > 0, Date().timeIntervalSince(entry.updated) >= Double(days) * 86_400 else { return false }
        let shown = UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Double]
        return shown?[entry.id] != entry.updated.timeIntervalSince1970
    }

    static func markShown(_ entry: WatchHistory.Entry) {
        var shown = (UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Double]) ?? [:]
        shown[entry.id] = entry.updated.timeIntervalSince1970
        UserDefaults.standard.set(shown, forKey: shownKey)
    }
}
