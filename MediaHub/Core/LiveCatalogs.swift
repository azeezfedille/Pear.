import Foundation

// Live TV and sports come from ordinary Stremio add-ons. Nothing here talks to a service of its own: it only
// recognises which of the installed add-ons' catalogues are live ones, and groups them for the Live page.

extension AddonManifest.CatalogDef {
    /// Catalogue types the Stremio protocol (and the add-ons built on it) use for live channels and live events.
    /// `tv` is the official one for TV channels; the others are what sports and event add-ons commonly declare.
    /// (`channel` is left out on purpose: that type is for YouTube-style channels whose streams hang off videos.)
    static let liveTypes: Set<String> = ["tv", "events", "event", "sport", "sports", "live"]

    var isLive: Bool { Self.liveTypes.contains(type.lowercased()) }

    /// The values the catalogue's `genre` extra offers, in the add-on's order.
    var genreOptions: [String] {
        let options = (extra ?? []).first { $0.name == "genre" }?.options ?? []
        return options.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The add-on can't answer without a genre, so the page has to pick one.
    var genreRequired: Bool { requiredExtras.contains("genre") }

    /// Listable on the Live page: nothing is required beyond what the page can supply (a genre).
    var isLiveBrowsable: Bool { isLive && requiredExtras.subtracting(["genre"]).isEmpty }
}

/// The two halves of the Live page.
enum LiveKind: String, CaseIterable, Identifiable {
    case tv, sports
    var id: String { rawValue }
    var title: String { self == .tv ? "TV" : "Sports" }
}

/// Words that mark a catalogue or a genre as sport. Compared by word prefix, so "Sports" and "Matches" match but a
/// channel called "TF1" doesn't match "f1".
enum LiveKeywords {
    private static let sports = [
        "sport", "football", "soccer", "basketball", "baseball", "hockey", "nba", "nfl", "mlb", "nhl", "ufc", "mma",
        "boxing", "wrestling", "wwe", "formula", "motogp", "tennis", "cricket", "rugby", "golf", "fixture", "match",
        "event", "league", "racing", "olympic", "cycling",
    ]

    static func isSports(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.contains { word in sports.contains { word.hasPrefix($0) } }
    }
}

/// One thing the Live page can list: a live catalogue of an installed add-on. A TV catalogue that offers a sports
/// genre (a single "all channels" catalogue with a "Sports" category) also appears under Sports, locked to that genre.
struct LiveSource: Identifiable, Hashable {
    let addon: Addon
    let catalog: AddonManifest.CatalogDef
    let kind: LiveKind
    var fixedGenre: String? = nil
    var title: String

    var id: String { addon.id + "|" + catalog.type + "|" + catalog.id + "|" + (fixedGenre ?? "") }
    /// The genre chips: none when the source is already locked to one.
    var genreOptions: [String] { fixedGenre == nil ? catalog.genreOptions : [] }
    var genreRequired: Bool { fixedGenre == nil && catalog.genreRequired }
    var supportsSkip: Bool { catalog.supportsSkip }
    var supportsSearch: Bool { catalog.isSearchable }

    static func == (a: LiveSource, b: LiveSource) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Every live source the given add-ons offer, in the user's add-on order.
    static func all(in addons: [Addon]) -> [LiveSource] {
        var out: [LiveSource] = []
        for addon in addons {
            for cat in addon.manifest.catalogs ?? [] where cat.isLiveBrowsable {
                let base = displayName(cat)
                if kindOf(cat) == .sports {
                    out.append(LiveSource(addon: addon, catalog: cat, kind: .sports, title: base))
                } else {
                    out.append(LiveSource(addon: addon, catalog: cat, kind: .tv, title: base))
                    for genre in cat.genreOptions where LiveKeywords.isSports(genre) {
                        out.append(LiveSource(addon: addon, catalog: cat, kind: .sports, fixedGenre: genre,
                                              title: base == genre ? genre : "\(base) · \(genre)"))
                    }
                }
            }
        }
        // Two add-ons that both call their catalogue "Sports" are told apart by the add-on's name.
        var counts: [String: Int] = [:]
        for s in out { counts["\(s.kind.rawValue)|\(s.title)", default: 0] += 1 }
        return out.map { s in
            var s = s
            if (counts["\(s.kind.rawValue)|\(s.title)"] ?? 0) > 1 { s.title = "\(s.addon.manifest.name) · \(s.title)" }
            return s
        }
    }

    private static func kindOf(_ cat: AddonManifest.CatalogDef) -> LiveKind {
        if ["sport", "sports", "events", "event"].contains(cat.type.lowercased()) { return .sports }
        return LiveKeywords.isSports((cat.name ?? "") + " " + cat.id) ? .sports : .tv
    }

    private static func displayName(_ cat: AddonManifest.CatalogDef) -> String {
        let raw = (cat.name ?? cat.id).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? cat.id : raw
    }
}
