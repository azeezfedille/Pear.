import Foundation

/// Who is in the titles you've watched, so a cast photo can say "also in Dark".
///
/// It works from your history outwards: each watched title's credits are fetched once and kept on disk, after which
/// any cast list is matched without another request.
actor CastIndex {
    static let shared = CastIndex()

    struct Credits: Codable, Sendable {
        /// "tv:70523" / "movie:603": the same title saved under its IMDb and TMDB ids counts once.
        let title: String
        let cast: Set<Int>
        let crew: Set<Int>
        let fetched: Date
    }

    private static let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("cast-index.json")
    /// A running show gains cast, so its credits are asked for again after this long.
    private static let seriesLifetime: TimeInterval = 30 * 86_400
    private static let limit = 600

    private var cache: [String: Credits] = [:]
    private var loaded = false

    /// The key a title is told apart by, or nil when TMDB can't place it (add-on specific ids).
    func key(for item: MetaPreview) async -> String? {
        guard let id = await TMDBClient.shared.tmdbIdentifier(for: item.id, type: item.type) else { return nil }
        return "\(item.type == "series" ? "tv" : "movie"):\(id)"
    }

    /// Credits for a handful of titles, in the order given. Titles that can't be looked up are left out.
    func credits(for items: [MetaPreview]) async -> [(MetaPreview, Credits)] {
        loadIfNeeded()
        var found: [Int: Credits] = [:]
        var fetched = false
        await withTaskGroup(of: (Int, Credits?, Bool).self) { group in
            for (i, item) in items.enumerated() {
                let stored = cache["\(item.type)|\(item.id)"]
                group.addTask {
                    if let stored, item.type != "series" || Date().timeIntervalSince(stored.fetched) < Self.seriesLifetime {
                        return (i, stored, false)
                    }
                    guard let id = await TMDBClient.shared.tmdbIdentifier(for: item.id, type: item.type),
                          let p = await TMDBClient.shared.peopleIDs(tmdb: id, type: item.type)
                    else { return (i, stored, false) }          // offline: an old answer beats none
                    let kind = item.type == "series" ? "tv" : "movie"
                    return (i, Credits(title: "\(kind):\(id)", cast: Set(p.cast), crew: Set(p.crew), fetched: .now), true)
                }
            }
            for await (i, c, new) in group {
                found[i] = c
                if new { fetched = true }
            }
        }
        for (i, c) in found { cache["\(items[i].type)|\(items[i].id)"] = c }
        if fetched { save() }
        return items.indices.compactMap { i in found[i].map { (items[i], $0) } }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let d = try? Data(contentsOf: Self.fileURL),
           let c = try? JSONDecoder().decode([String: Credits].self, from: d) { cache = c }
    }

    private func save() {
        if cache.count > Self.limit {
            let newest = cache.sorted { $0.value.fetched > $1.value.fetched }.prefix(Self.limit * 2 / 3)
            cache = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        if let d = try? JSONEncoder().encode(cache) { try? d.write(to: Self.fileURL, options: .atomic) }
    }
}
