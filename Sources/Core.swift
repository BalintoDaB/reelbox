import Foundation
import AVFoundation

struct Media: Codable, Hashable, Identifiable {
    let id: Int
    var media_type: String?
    var title: String?
    var name: String?
    var overview: String?
    var poster_path: String?
    var release_date: String?
    var first_air_date: String?
    var kind: String { media_type ?? (title != nil ? "movie" : "tv") }
    var label: String { title ?? name ?? "Untitled" }
    var year: String { String((release_date ?? first_air_date ?? "").prefix(4)) }
    var poster: URL? { poster_path.flatMap { URL(string: "https://image.tmdb.org/t/p/w342" + $0) } }
}

struct Item: Codable, Hashable {
    var media: Media
    var season: Int?
    var episode: Int?
    var key: String {
        "\(media.kind)-\(media.id)" + (season.map { "-s\($0)e\(episode ?? 0)" } ?? "")
    }
    var label: String {
        media.label + (season.map { " S\($0) E\(episode ?? 0)" } ?? "")
    }
}

struct Record: Codable, Identifiable {
    var item: Item
    var position = 0.0
    var duration = 0.0
    var watched = 0.0
    var updated = Date.distantPast
    var file: String?
    var downloaded = false
    var id: String { item.key }
    var fraction: Double { duration > 0 ? min(position / duration, 1) : 0 }
    var localURL: URL? {
        guard downloaded, let file else { return nil }
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

struct Source: Codable, Identifiable {
    var id = UUID()
    var movie = ""
    var series = ""
}

@Observable final class Store {
    static let shared = Store()
    private(set) var records: [String: Record] = [:]
    var progress: [String: Double] = [:]
    var message: String?
    var tmdbKey = UserDefaults.standard.string(forKey: "tmdbKey") ?? "" {
        didSet { UserDefaults.standard.set(tmdbKey, forKey: "tmdbKey") }
    }
    var sources = Store.loadSources() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(sources), forKey: "sources") }
    }
    private let db = URL.documentsDirectory.appendingPathComponent("library.json")

    init() {
        if let data = try? Data(contentsOf: db), let saved = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = saved
        }
    }

    private static func loadSources() -> [Source] {
        if let data = UserDefaults.standard.data(forKey: "sources"),
           let saved = try? JSONDecoder().decode([Source].self, from: data) { return saved }
        // Convert links saved by version 1.0.
        return (UserDefaults.standard.stringArray(forKey: "links") ?? []).map { link in
            if link.contains("{id}") { return Source(movie: link, series: link) }
            let base = link.hasSuffix("/") ? String(link.dropLast()) : link
            return Source(movie: base + "/{id}", series: base + "/{id}/{season}/{episode}")
        }
    }

    func update(_ item: Item, _ change: (inout Record) -> Void) {
        var record = records[item.key] ?? Record(item: item)
        change(&record)
        records[item.key] = record
        try? JSONEncoder().encode(records).write(to: db, options: .atomic)
    }
}

struct Page: Decodable { let results: [Media] }
struct Show: Decodable { let seasons: [Season] }
struct Season: Decodable, Hashable { let season_number: Int; let name: String }
struct SeasonDetail: Decodable { let episodes: [Episode] }
struct Episode: Decodable, Hashable { let episode_number: Int; let name: String; let runtime: Int? }

enum TMDB {
    static func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        let key = Store.shared.tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = URLComponents(string: "https://api.themoviedb.org/3/" + path)!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let token = key.hasPrefix("eyJ")
        if !token { parts.queryItems?.append(URLQueryItem(name: "api_key", value: key)) }
        var request = URLRequest(url: parts.url!)
        if token { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.userAuthenticationRequired) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func list(_ path: String, query: [String: String] = [:]) async throws -> [Media] {
        let page: Page = try await get(path, query: query)
        return page.results.filter { $0.media_type != "person" }
    }
}

struct Stream {
    let url: URL
    let hls: Bool
    var headers: [String: String] = [:]
    var cookies: [HTTPCookie] = []
    var asset: AVURLAsset {
        var options: [String: Any] = [AVURLAssetHTTPCookiesKey: cookies]
        if !headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = headers }
        return AVURLAsset(url: url, options: options)
    }
}

enum Resolver {
    static func link(_ template: String, _ item: Item) -> URL? {
        var s = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.contains("://") { s = "https://" + s }
        s = s.replacingOccurrences(of: "{id}", with: String(item.media.id))
            .replacingOccurrences(of: "{season}", with: item.season.map(String.init) ?? "")
            .replacingOccurrences(of: "{episode}", with: item.episode.map(String.init) ?? "")
        return URL(string: s)
    }

    /// Tries each source in order and returns the first one that actually plays.
    static func resolve(_ item: Item) async -> Stream? {
        for source in Store.shared.sources {
            guard let url = link(item.season == nil ? source.movie : source.series, item),
                  let stream = try? await probe(url),
                  (try? await stream.asset.load(.isPlayable)) == true else { continue }
            return stream
        }
        return nil
    }

    private static func probe(_ url: URL, depth: Int = 0) async throws -> Stream? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { return nil }
        let type = (http.mimeType ?? "").lowercased()
        let final = http.url ?? url
        if type.contains("html") { return await WebExtractor().extract(url) }
        guard (200..<300).contains(http.statusCode) else { return nil }
        if type.contains("mpegurl") || final.pathExtension == "m3u8" { return Stream(url: final, hls: true) }
        if type.hasPrefix("video/") || ["mp4", "m4v", "mov"].contains(final.pathExtension) { return Stream(url: final, hls: false) }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= 65536 { break }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#EXTM3U") { return Stream(url: final, hls: true) }
        guard depth == 0 else { return nil }
        let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        let found = json.flatMap { find($0) } ?? (text.hasPrefix("http") ? text : nil)
        guard let found, let next = URL(string: found) else { return nil }
        return try await probe(next, depth: 1)
    }

    private static func find(_ json: Any) -> String? {
        if let s = json as? String {
            let media = [".m3u8", ".mp4", ".m4v", ".mov"].contains { s.lowercased().contains($0) }
            return s.hasPrefix("http") && media ? s : nil
        }
        if let list = json as? [Any] { return list.lazy.compactMap { find($0) }.first }
        if let dict = json as? [String: Any] {
            for key in ["url", "stream", "file", "embed"] {
                if let s = dict[key] as? String, s.hasPrefix("http") { return s }
            }
            return dict.keys.sorted().lazy.compactMap { find(dict[$0]!) }.first
        }
        return nil
    }
}
