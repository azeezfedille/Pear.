import Foundation

// Sharing the host's stream with the room (the host's "Share my stream" switch). Not compiled: the owner's CI builds it.

/// What may go to the room, and how a guest turns it back into something to play.
///
/// A link is only sent when a guest could open it and it hands over no server account: http(s), a public host, and never a
/// Jellyfin or Plex link (those carry the server's token). The host's redirects are followed first, because add-on
/// "resolve" links often carry the debrid key in the address, while the file link behind them does not.
enum PartyShare {
    /// The guest's source line while the host's stream plays.
    static let chip = "Host's stream"

    /// Whether this is worth a network lookup. Torrents are answered by `torrent(_:for:)`.
    static func canLink(_ request: PlayRequest) -> Bool {
        guard request.p2p == nil, !request.isLive else { return false }
        if request.sourceAddonID?.hasPrefix("pear-server://") == true { return false }
        return isPublic(request.url)
    }

    /// A torrent has no link: the room gets the trackers, which tells guests they may open the hash directly.
    static func torrent(_ source: PartySource, for request: PlayRequest) -> PartySource? {
        guard let p2p = request.p2p, !request.isLive else { return nil }
        var shared = source
        // A tracker address with anything past "/announce" can hold a private passkey.
        shared.trackers = Array(p2p.trackers.filter { raw in
            guard let parts = URLComponents(string: raw), parts.query == nil, parts.user == nil else { return false }
            return ["", "/", "/announce"].contains(parts.path)
        }.prefix(12))
        return shared
    }

    /// `source` with the link to the file the host is playing. Nil when it can't be shared.
    static func linked(_ source: PartySource, for request: PlayRequest) async -> PartySource? {
        guard canLink(request),
              let final = await finalURL(request.url, headers: request.headers), isPublic(final) else { return nil }
        var shared = source
        shared.url = final.absoluteString
        shared.headers = request.headers.isEmpty ? nil : request.headers
        return shared
    }

    /// Guest: what plays the host's stream. Nil when the room shares none, or this device can't open it.
    static func request(from source: PartySource) -> PlayRequest? {
        let url: URL
        var p2p: P2PSource? = nil
        if let link = source.url.flatMap(URL.init(string:)), isPublic(link) {
            url = link
        } else if let trackers = source.trackers, let hash = source.p2pHash,
                  P2PSettings.isEnabled, P2PNetwork.shared.allowed {
            url = P2PManager.placeholderURL
            p2p = P2PSource(infoHash: hash, trackers: trackers, fileIdx: source.fileIdx)
        } else {
            return nil
        }
        let isSeries = source.type == "series"
        // No add-on id: the guest can still pick their own copy of the same release from the sources list.
        return PlayRequest(
            url: url, headers: source.headers ?? [:], item: source.item,
            key: isSeries ? "\(source.season ?? 0):\(source.episode ?? 0)" : "movie",
            imdb: source.imdb,
            season: isSeries ? source.season : nil, episode: isSeries ? source.episode : nil,
            episodeTitle: source.episodeTitle, p2p: p2p)
    }

    /// An http(s) address outside this network, with no media-server token in it.
    static func isPublic(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        let tokens: Set<String> = ["x-plex-token", "api_key", "apikey"]
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if query.contains(where: { tokens.contains($0.name.lowercased()) }) { return false }

        if host.contains(":") {   // IPv6: loopback, link-local and unique-local stay home
            return !(host == "::1" || ["fe80", "fc", "fd"].contains(where: host.hasPrefix))
        }
        if !host.contains(".") || host.hasSuffix(".local") || host.hasSuffix(".lan") { return false }
        let labels = host.split(separator: ".")
        let octets = labels.compactMap { Int($0) }
        guard labels.count == 4, octets.count == 4 else { return true }   // a name, not an IPv4 address
        switch (octets[0], octets[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return false
        case (172, 16...31): return false
        default: return true
        }
    }

    /// Where the link ends up after redirects. Asks for one byte, so nothing is downloaded.
    private static func finalURL(_ url: URL, headers: [String: String]) async -> URL? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()   // a server that ignores Range would send the whole file
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return http.url
        } catch {
            return nil
        }
    }
}

extension PartySource {
    /// Whether the host's own stream came with it.
    var hasSharedStream: Bool { url != nil || trackers != nil }

    /// The same title and release with the shared stream taken out.
    var withoutSharedStream: PartySource {
        var copy = self
        copy.url = nil
        copy.headers = nil
        copy.trackers = nil
        return copy
    }
}
