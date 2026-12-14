import Foundation

/// Subset of the iTunes Search API response we use.
/// Docs: https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/
struct ITunesSearchResponse: Codable {
    let resultCount: Int
    let results: [ITunesTrack]
}

struct ITunesTrack: Codable, Identifiable, Equatable {
    let trackId: Int?
    let trackName: String?
    let artistName: String?
    let artworkUrl100: String?
    let previewUrl: String?

    var id: Int { trackId ?? (trackName ?? "track").hashValue }

    var artworkURL: URL? { artworkUrl100.flatMap(URL.init(string:)) }
    var previewURL: URL? { previewUrl.flatMap(URL.init(string:)) }
}

enum ITunesError: LocalizedError {
    case badURL
    case badStatus(Int)
    case noResults

    var errorDescription: String? {
        switch self {
        case .badURL: return "Couldn't build the search URL."
        case .badStatus(let code): return "iTunes returned an error (HTTP \(code))."
        case .noResults: return "No song preview was found for this one."
        }
    }
}

/// Talks to https://itunes.apple.com/search with async/await + Codable. No API key needed.
struct ITunesService {
    var session: URLSession = .shared

    /// GET https://itunes.apple.com/search?term={term}&media=music&entity=song&limit=1
    func firstTrack(for term: String) async throws -> ITunesTrack {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),       // URLComponents percent-encodes this for us
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = components?.url else { throw ITunesError.badURL }

        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ITunesError.badStatus(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        guard let track = decoded.results.first else { throw ITunesError.noResults }
        return track
    }
}
