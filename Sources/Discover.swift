import SwiftUI

/// Titles saved for later.
@Observable final class Watchlist {
    static let shared = Watchlist()
    private(set) var items: [Media] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: "watchlist") }
    }
    init() {
        if let data = UserDefaults.standard.data(forKey: "watchlist"),
           let saved = try? JSONDecoder().decode([Media].self, from: data) { items = saved }
    }
    func contains(_ media: Media) -> Bool {
        items.contains { $0.id == media.id && $0.kind == media.kind }
    }
    func toggle(_ media: Media) {
        if contains(media) {
            items.removeAll { $0.id == media.id && $0.kind == media.kind }
        } else {
            var saved = media
            saved.media_type = media.kind
            items.insert(saved, at: 0)
        }
    }
}

/// One TMDB list that can be shown as a row or a full grid.
struct Shelf: Hashable {
    let title: String
    let path: String
    var query: [String: String] = [:]
}

struct PosterRow: View {
    let items: [Media]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(items, id: \.self) { media in
                    MediaLink(media: media) {
                        VStack(alignment: .leading) {
                            Poster(media: media)
                            Text(media.label).font(.caption.weight(.semibold)).lineLimit(1)
                        }
                        .frame(width: 120)
                    }
                }
            }
            .padding(.horizontal)
        }
    }
}

struct ShelfRow: View {
    let shelf: Shelf
    @State private var items: [Media] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if items.isEmpty {
                Color.clear.frame(height: 1)
            } else {
                // The heading itself opens the full list.
                NavigationLink { ShelfGrid(shelf: shelf) } label: {
                    HStack(spacing: 0) {
                        Heading(text: shelf.title)
                        Image(systemName: "chevron.right").font(.subheadline.bold())
                            .foregroundStyle(.secondary).padding(.leading, -10)
                    }
                }
                .buttonStyle(.plain)
                PosterRow(items: items)
            }
        }
        .task(id: shelf) {
            items = (try? await TMDB.list(shelf.path, query: shelf.query)) ?? []
        }
    }
}

/// Endless grid: loads the next page when the spinner scrolls into view.
struct ShelfGrid: View {
    let shelf: Shelf
    @State private var items: [Media] = []
    @State private var page = 1
    @State private var done = false
    var body: some View {
        ScrollView {
            LazyVStack {
                MediaGrid(items: items)
                if !done {
                    ProgressView().padding().id(page).task { await load() }
                } else if items.isEmpty {
                    ContentUnavailableView("Nothing found", systemImage: "film.stack")
                }
            }
        }
        .background { Ambient(url: items.first?.poster) }
        .navigationTitle(shelf.title)
    }
    private func load() async {
        let query = shelf.query.merging(["page": String(page)]) { _, new in new }
        guard var found = try? await TMDB.list(shelf.path, query: query) else { return }
        let seen = Set(items.map(\.id))
        found.removeAll { seen.contains($0.id) }
        if found.isEmpty { done = true; return }
        items += found
        page += 1
    }
}

/// A genre shown as artwork from one of its popular titles.
struct GenreTile: View {
    let shelf: Shelf
    @State private var art: URL?
    var body: some View {
        NavigationLink { ShelfGrid(shelf: shelf) } label: {
            Color.white.opacity(0.08)
                .frame(width: 160, height: 100)
                .overlay {
                    AsyncImage(url: art, transaction: Transaction(animation: .easeOut)) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                }
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottomLeading) {
                    Text(shelf.title).font(.headline).fontWidth(.expanded).lineLimit(1)
                        .minimumScaleFactor(0.7).padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.18)))
        }
        .buttonStyle(Press())
        .task(id: shelf) {
            let found = (try? await TMDB.list(shelf.path, query: shelf.query)) ?? []
            art = found.filter { $0.poster != nil }.randomElement()?.poster
        }
    }
}

struct DiscoverView: View {
    @Environment(Store.self) private var store
    @State private var kind = "movie"
    @State private var surprise: Media?
    @State private var picked: Shelf?
    @State private var rolling = false
    @State private var backdrop: URL?

    private var isMovie: Bool { kind == "movie" }
    private var dateKey: String { isMovie ? "primary_release_date" : "first_air_date" }

    private func find(_ title: String, _ extra: [String: String]) -> Shelf {
        let query = ["sort_by": "popularity.desc"].merging(extra) { _, new in new }
        return Shelf(title: title, path: "discover/\(kind)", query: query)
    }

    private var shelves: [Shelf] {
        let tomorrow = Date.now.addingTimeInterval(86400).formatted(.iso8601.year().month().day())
        return [
            Shelf(title: isMovie ? "In cinemas" : "On the air", path: isMovie ? "movie/now_playing" : "tv/on_the_air"),
            find("Hidden gems", ["sort_by": "vote_average.desc", "vote_average.gte": "7.3", "vote_count.gte": "150", "vote_count.lte": "1500"]),
            Shelf(title: "All-time best", path: "\(kind)/top_rated"),
            isMovie
                ? find("Under 95 minutes", ["with_runtime.lte": "95", "with_runtime.gte": "60", "vote_average.gte": "6.8", "vote_count.gte": "300"])
                : find("Mini-series", ["with_type": "2", "vote_count.gte": "100"]),
            find("Coming soon", ["\(dateKey).gte": tomorrow])
        ]
    }

    private var genres: [Shelf] {
        let list = isMovie
            ? [("Action", "28"), ("Comedy", "35"), ("Horror", "27"), ("Sci-Fi", "878"), ("Thriller", "53"), ("Romance", "10749"), ("Crime", "80"), ("Animation", "16"), ("Family", "10751"), ("Documentary", "99")]
            : [("Action", "10759"), ("Comedy", "35"), ("Drama", "18"), ("Sci-Fi & Fantasy", "10765"), ("Mystery", "9648"), ("Crime", "80"), ("Animation", "16"), ("Family", "10751"), ("Documentary", "99")]
        return list.map { find($0.0, ["with_genres": $0.1]) }
    }

    private var services: [Shelf] {
        let region = Locale.current.region?.identifier ?? "US"
        return [("Netflix", "8"), ("Prime Video", "9|119"), ("Disney+", "337"), ("HBO Max", "1899"), ("Apple TV+", "350"), ("SkyShowtime", "1773")].map {
            find($0.0, ["with_watch_providers": $0.1, "watch_region": region, "with_watch_monetization_types": "flatrate"])
        }
    }

    private var decades: [Shelf] {
        [2020, 2010, 2000, 1990, 1980, 1970].map {
            find("\($0)s", ["\(dateKey).gte": "\($0)-01-01", "\(dateKey).lte": "\($0 + 9)-12-31", "vote_count.gte": "200"])
        }
    }

    private var world: [Shelf] {
        [("Hungarian", "hu"), ("Korean", "ko"), ("Japanese", "ja"), ("French", "fr"), ("Spanish", "es")].map {
            find($0.0, ["with_original_language": $0.1])
        }
    }

    var body: some View {
        ScrollView {
            if store.tmdbKey.isEmpty {
                ContentUnavailableView("Add your TMDB key", systemImage: "key", description: Text("Paste it in Settings to start discovering."))
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    Picker("Type", selection: $kind) {
                        Text("Movies").tag("movie")
                        Text("Series").tag("tv")
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    ShelfRow(shelf: Shelf(title: "Popular now", path: "\(kind)/popular"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(rows: [GridItem(.fixed(100), spacing: 12), GridItem(.fixed(100))], spacing: 12) {
                            ForEach(genres, id: \.self) { GenreTile(shelf: $0) }
                        }
                        .padding(.horizontal)
                    }
                    ForEach(shelves, id: \.self) { ShelfRow(shelf: $0) }
                }
                .padding(.vertical)
            }
        }
        .background { Ambient(url: backdrop) }
        .navigationTitle("Discover")
        .task(id: kind + store.tmdbKey) {
            guard !store.tmdbKey.isEmpty else { return }
            let popular = (try? await TMDB.list("\(kind)/popular")) ?? []
            backdrop = popular.first?.poster
        }
        .toolbar {
            if !store.tmdbKey.isEmpty {
                Button("Surprise me", systemImage: "dice") { Task { await roll() } }
                    .disabled(rolling)
                Menu("Browse", systemImage: "line.3.horizontal.decrease") {
                    submenu("Streaming on (JustWatch)", "play.tv", services)
                    submenu("Decades", "calendar", decades)
                    submenu("Around the world", "globe", world)
                }
            }
        }
        .navigationDestination(item: $surprise) { DetailView(media: $0) }
        .navigationDestination(item: $picked) { ShelfGrid(shelf: $0) }
    }

    private func submenu(_ title: String, _ icon: String, _ list: [Shelf]) -> some View {
        Menu(title, systemImage: icon) {
            ForEach(list, id: \.self) { shelf in
                Button(shelf.title) { picked = shelf }
            }
        }
    }

    private func roll() async {
        rolling = true
        defer { rolling = false }
        let query = ["page": String(Int.random(in: 1...15)), "sort_by": "popularity.desc", "vote_average.gte": "6.5", "vote_count.gte": "200"]
        surprise = (try? await TMDB.list("discover/\(kind)", query: query))?.randomElement()
        if surprise == nil { store.message = "Couldn't pick a title. Check your connection and TMDB key." }
    }
}
