import Foundation

/// One written verdict on the Discover preview, from a critic or a viewer.
struct ReviewQuote: Identifiable, Sendable {
    let id: String
    let author: String
    let score: String?
    let text: String
    var url: URL? = nil
}

/// Critic quotes (collected by Metacritic) and featured viewer reviews, as IMDb serves them to its own website.
/// This is not a public API: there is no key and no promise it stays as it is. Any failure just returns an empty
/// list, and the preview hides that section.
actor IMDbReviewsClient {
    static let shared = IMDbReviewsClient()
    private var criticCache: [String: [ReviewQuote]] = [:]
    private var viewerCache: [String: [ReviewQuote]] = [:]

    private struct Response<Title: Decodable>: Decodable {
        struct Payload: Decodable { let title: Title? }
        let data: Payload?
    }
    private struct Edges<Node: Decodable>: Decodable {
        struct Edge: Decodable { let node: Node }
        let edges: [Edge]?
    }

    private struct CriticTitle: Decodable {
        struct Metacritic: Decodable { let reviews: Edges<Critic>? }
        struct Critic: Decodable {
            struct Quote: Decodable { let value: String? }
            let reviewer: String?; let site: String?; let url: String?; let score: Int?; let quote: Quote?
        }
        let metacritic: Metacritic?
    }

    private struct ViewerTitle: Decodable {
        struct Review: Decodable {
            struct Author: Decodable { let nickName: String? }
            struct Body: Decodable {
                struct Markdown: Decodable { let plainText: String? }
                let originalText: Markdown?
            }
            let id: String; let authorRating: Int?; let spoiler: Bool?; let author: Author?; let text: Body?
        }
        let featuredReviews: Edges<Review>?
    }

    func critics(imdb: String) async -> [ReviewQuote] {
        if let hit = criticCache[imdb] { return hit }
        let query = "query($id: ID!) { title(id: $id) { metacritic { reviews(first: 8) { edges { node { reviewer site url score quote { value } } } } } } }"
        guard let title: CriticTitle = await fetch(query, imdb: imdb) else { return [] }
        let out = (title.metacritic?.reviews?.edges ?? []).enumerated().compactMap { index, edge -> ReviewQuote? in
            let c = edge.node
            guard let text = c.quote?.value, !text.isEmpty else { return nil }
            let author = [c.site, c.reviewer].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return ReviewQuote(id: "critic-\(index)", author: author.isEmpty ? "Critic" : author,
                               score: c.score.map { "\($0)/100" }, text: text,
                               url: c.url.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil })
        }
        criticCache[imdb] = out
        return out
    }

    func viewers(imdb: String) async -> [ReviewQuote] {
        if let hit = viewerCache[imdb] { return hit }
        let query = "query($id: ID!) { title(id: $id) { featuredReviews(first: 5) { edges { node { id authorRating spoiler author { nickName } text { originalText { plainText } } } } } } }"
        guard let title: ViewerTitle = await fetch(query, imdb: imdb) else { return [] }
        let out = (title.featuredReviews?.edges ?? []).compactMap { edge -> ReviewQuote? in
            let r = edge.node
            guard r.spoiler != true, let text = r.text?.originalText?.plainText, !text.isEmpty else { return nil }
            return ReviewQuote(id: r.id, author: r.author?.nickName ?? "IMDb user",
                               score: r.authorRating.map { "★ \($0)/10" }, text: text)
        }
        viewerCache[imdb] = out
        return out
    }

    private func fetch<Title: Decodable>(_ query: String, imdb: String) async -> Title? {
        guard imdb.hasPrefix("tt"), let url = URL(string: "https://caching.graphql.imdb.com/") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("imdb-web-next", forHTTPHeaderField: "x-imdb-client-name")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": ["id": imdb]])
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Response<Title>.self, from: data))?.data?.title
    }
}
