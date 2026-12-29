import Foundation
import os

/// A stream's picture size as far as its add-on says (name, description or file name).
enum StreamResolution: Int, CaseIterable, Identifiable, Sendable {
    case uhd = 2160, qhd = 1440, fhd = 1080, hd = 720, sd = 480
    /// The add-on gave no size, so it can't be told.
    case unlabelled = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .uhd: "4K"
        case .qhd: "1440p"
        case .fhd: "1080p"
        case .hd: "720p"
        case .sd: "SD"
        case .unlabelled: "Unlabelled"
        }
    }
}

/// What can be read off a stream's text. Add-ons only describe streams in free text, so this looks for the usual
/// tags ("1080p", "4K", "HDR10", "DV").
enum StreamTraits {
    struct Info: Sendable {
        let resolution: StreamResolution
        let hdr: Bool
    }

    /// Holds one stream's answer. Lists are filtered again on every redraw and can run to hundreds of streams, so
    /// each is read once; copies of a `StreamItem` share the same holder.
    final class Memo: Sendable {
        private let stored = OSAllocatedUnfairLock<Info?>(initialState: nil)
        var info: Info? {
            get { stored.withLock { $0 } }
            set { stored.withLock { $0 = newValue } }
        }
    }

    private static func rx(_ pattern: String) -> NSRegularExpression {
        // Fixed patterns, checked by hand: they can't fail to compile.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // A number only counts with its "p" / "i" ("1080p"), or as the height of a size ("1920x1080"): a bare "720"
    // is as likely to be "720 MB".
    private static let resolutionPatterns: [(StreamResolution, NSRegularExpression)] = [
        (.uhd, rx("(?<![0-9a-z])2160[pi]|(?<![0-9a-z])(4k|uhd)(?![0-9a-z])|x2160(?![0-9])")),
        (.qhd, rx("(?<![0-9a-z])1440[pi]|(?<![0-9a-z])qhd(?![0-9a-z])|x1440(?![0-9])")),
        (.fhd, rx("(?<![0-9a-z])1080[pi]|(?<![0-9a-z])(fhd|full\\s?hd)(?![0-9a-z])|x1080(?![0-9])")),
        (.hd, rx("(?<![0-9a-z])720[pi]|x720(?![0-9])")),
        (.sd, rx("(?<![0-9a-z])(576|480|360|240)[pi]|(?<![0-9a-z])(sd|dvdrip)(?![0-9a-z])|x(576|480|360)(?![0-9])"))
    ]
    private static let hdrPattern =
        rx("(?<![0-9a-z])(hdr10\\+?|hdr|dovi|dolby\\s?vision|dv)(?![0-9a-z])")

    private static func describe(_ s: StreamItem) -> String {
        [s.name, s.title, s.description, s.behaviorHints?.filename]
            .compactMap { $0 }.joined(separator: "\n")
    }

    static func info(for s: StreamItem) -> Info {
        if let hit = s.traitsMemo.info { return hit }
        let text = describe(s)
        let range = NSRange(text.startIndex..., in: text)
        let resolution = resolutionPatterns.first { $0.1.firstMatch(in: text, range: range) != nil }?.0 ?? .unlabelled
        let hdr = hdrPattern.firstMatch(in: text, range: range) != nil
        let info = Info(resolution: resolution, hdr: hdr)
        s.traitsMemo.info = info
        return info
    }
}

extension StreamItem {
    var resolution: StreamResolution { StreamTraits.info(for: self).resolution }
    var isHDR: Bool { StreamTraits.info(for: self).hdr }
}

/// Narrows a sources list by picture quality. Works next to `SourceFilter` (which narrows by add-on).
struct QualityFilter: Equatable {
    /// Empty means every size.
    var resolutions: Set<StreamResolution> = []
    var hdrOnly = false

    var isActive: Bool { !resolutions.isEmpty || hdrOnly }

    func matches(_ s: StreamItem) -> Bool {
        guard isActive else { return true }
        let info = StreamTraits.info(for: s)
        if !resolutions.isEmpty && !resolutions.contains(info.resolution) { return false }
        if hdrOnly && !info.hdr { return false }
        return true
    }

    func apply(_ groups: [(Addon, [StreamItem])]) -> [(Addon, [StreamItem])] {
        guard isActive else { return groups }
        return groups.compactMap { addon, items -> (Addon, [StreamItem])? in
            let kept = items.filter(matches)
            return kept.isEmpty ? nil : (addon, kept)
        }
    }

    /// How many sources the filter hides out of those the add-on filter left.
    func hiddenCount(in groups: [(Addon, [StreamItem])]) -> Int {
        guard isActive else { return 0 }
        var n = 0
        for (_, items) in groups { n += items.filter { !matches($0) }.count }
        return n
    }

    // MARK: Saved choice

    /// Comma-separated tokens: resolution raw values, and "hdr".
    var raw: String {
        var parts = StreamResolution.allCases.filter { resolutions.contains($0) }.map { String($0.rawValue) }
        if hdrOnly { parts.append("hdr") }
        return parts.joined(separator: ",")
    }

    init() {}

    init(raw: String) {
        for token in raw.split(separator: ",") {
            if token == "hdr" { hdrOnly = true }
            else if let n = Int(token), let r = StreamResolution(rawValue: n) { resolutions.insert(r) }
        }
    }
}

/// The saved quality filter. One `@AppStorage` string holds it as JSON: network key -> filter. "*" is the filter that
/// applies on every network, used when "Remember per network" is off and on networks with no choice of their own.
enum QualityPrefs {
    static let storageKey = "sources.quality"
    private static let everywhere = "*"

    private static func decode(_ raw: String) -> [String: String] {
        guard let data = raw.data(using: .utf8),
              let d = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return d
    }

    private static func slot(for network: NetworkIdentity) -> String {
        PerNetwork.enabled && network.kind != .other ? network.key : everywhere
    }

    static func filter(in raw: String, network: NetworkIdentity) -> QualityFilter {
        let d = decode(raw)
        let saved = d[slot(for: network)] ?? d[everywhere] ?? ""
        return QualityFilter(raw: saved)
    }

    /// The stored string after `filter` is chosen on `network`. An empty choice is kept for a network (it overrides
    /// the "everywhere" filter) rather than deleted.
    static func updating(_ raw: String, network: NetworkIdentity, with filter: QualityFilter) -> String {
        var d = decode(raw)
        d[slot(for: network)] = filter.raw
        guard let data = try? JSONEncoder().encode(d), let out = String(data: data, encoding: .utf8) else { return raw }
        return out
    }

    /// Networks that have a filter of their own, for the Settings list.
    static func networkKeys(in raw: String) -> [String] {
        decode(raw).filter { $0.key != everywhere && !$0.value.isEmpty }.map { $0.key }.sorted()
    }

    static func clearing(_ raw: String, networkKey: String) -> String {
        var d = decode(raw)
        d[networkKey] = nil
        guard let data = try? JSONEncoder().encode(d), let out = String(data: data, encoding: .utf8) else { return raw }
        return out
    }
}
