import SwiftUI

@main struct ReelboxApp: App {
    @State private var store = Store.shared
    init() { Downloads.shared.restore() }
    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Home", systemImage: "house") { NavigationStack { HomeView() } }
                Tab("Downloads", systemImage: "arrow.down.circle") { NavigationStack { DownloadsView() } }
                Tab("Settings", systemImage: "gearshape") { NavigationStack { SettingsView() } }
                Tab(role: .search) { NavigationStack { SearchView() } }
            }
            .environment(store)
            .preferredColorScheme(.dark)
            .tint(.orange)
            .alert(store.message ?? "", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {}
        }
    }
}

struct Poster: View {
    let media: Media
    var body: some View {
        Color.white.opacity(0.08)
            .aspectRatio(2/3, contentMode: .fit)
            .overlay {
                AsyncImage(url: media.poster) { $0.resizable().scaledToFill() } placeholder: { Image(systemName: "film") }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct MediaGrid: View {
    let items: [Media]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 12, alignment: .top)], spacing: 18) {
            ForEach(items, id: \.self) { media in
                NavigationLink { DetailView(media: media) } label: {
                    VStack(alignment: .leading) {
                        Poster(media: media)
                        Text(media.label).font(.caption).lineLimit(1)
                        Text(media.year).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }
}

struct HomeView: View {
    @Environment(Store.self) private var store
    @State private var trending: [Media] = []
    @State private var error = false
    private var resume: [Record] {
        store.records.values.filter { $0.position > 5 && $0.fraction < 0.95 }.sorted { $0.updated > $1.updated }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !resume.isEmpty {
                    Text("Continue Watching").font(.title3.bold()).padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(resume) { record in
                                NavigationLink { DetailView(media: record.item.media) } label: {
                                    VStack {
                                        Poster(media: record.item.media)
                                        ProgressView(value: record.fraction)
                                        Text(record.item.label).font(.caption).lineLimit(1)
                                    }
                                    .frame(width: 120)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                Text("Trending").font(.title3.bold()).padding(.horizontal)
                if store.tmdbKey.isEmpty || error {
                    Text("Add a valid TMDB key in Settings, then pull to refresh.").foregroundStyle(.secondary).padding(.horizontal)
                }
                MediaGrid(items: trending)
            }
        }
        .navigationTitle("Reelbox")
        .task(id: store.tmdbKey) { await load() }
        .refreshable { await load() }
    }
    private func load() async {
        guard !store.tmdbKey.isEmpty else { return }
        do { trending = try await TMDB.list("trending/all/week"); error = false } catch { self.error = true }
    }
}

struct SearchView: View {
    @State private var query = ""
    @State private var results: [Media] = []
    var body: some View {
        ScrollView { MediaGrid(items: results) }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Movies and series")
            .task(id: query) {
                guard !query.isEmpty else { results = []; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                if let found = try? await TMDB.list("search/multi", query: ["query": query]) { results = found }
            }
    }
}

struct DetailView: View {
    let media: Media
    @State private var seasons: [Season] = []
    @State private var season: Int?
    @State private var episodes: [Episode] = []
    var body: some View {
        List {
            Section {
                Poster(media: media).frame(maxHeight: 280).frame(maxWidth: .infinity)
                Text(media.overview ?? "").foregroundStyle(.secondary)
                if media.kind == "movie" { ItemRow(item: Item(media: media), title: "Movie") }
            }
            if media.kind == "tv" {
                Picker("Season", selection: $season) {
                    ForEach(seasons, id: \.self) { Text($0.name).tag(Int?.some($0.season_number)) }
                }
                ForEach(episodes, id: \.self) { episode in
                    ItemRow(item: Item(media: media, season: season, episode: episode.episode_number),
                            title: "\(episode.episode_number). \(episode.name)")
                }
            }
        }
        .navigationTitle(media.label)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard media.kind == "tv", seasons.isEmpty,
                  let show: Show = try? await TMDB.get("tv/\(media.id)") else { return }
            seasons = show.seasons
            season = (seasons.first { $0.season_number > 0 } ?? seasons.first)?.season_number
        }
        .task(id: season) {
            episodes = []
            guard let season, let detail: SeasonDetail = try? await TMDB.get("tv/\(media.id)/season/\(season)") else { return }
            episodes = detail.episodes
        }
    }
}

struct ItemRow: View {
    @Environment(Store.self) private var store
    let item: Item
    let title: String
    @State private var busy = false
    var body: some View {
        let record = store.records[item.key]
        HStack {
            Button { open(download: false) } label: {
                HStack {
                    Image(systemName: "play.circle.fill").font(.title2)
                    VStack(alignment: .leading) {
                        Text(title).foregroundStyle(.primary)
                        if let record, record.position > 5 {
                            ProgressView(value: record.fraction)
                            Text("Resume at \(time(record.position)) · watched \(time(record.watched))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            if busy {
                ProgressView()
            } else if let value = store.progress[item.key] {
                Button { Downloads.shared.remove(item) } label: {
                    Text("\(Int(value * 100))% ✕").font(.caption.monospacedDigit())
                }
            } else if record?.localURL != nil {
                Button { Downloads.shared.remove(item) } label: { Image(systemName: "trash") }
            } else {
                Button { open(download: true) } label: { Image(systemName: "arrow.down.circle").font(.title2) }
            }
        }
        .buttonStyle(.borderless)
        .disabled(busy)
    }
    private func open(download: Bool) {
        if !download, let local = store.records[item.key]?.localURL {
            Player.shared.play(item, url: local)
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            guard let stream = await Resolver.resolve(item) else {
                store.message = store.links.isEmpty ? "Add a source link in Settings first." : "None of your links returned a playable stream."
                return
            }
            if download { Downloads.shared.start(item, stream) } else { Player.shared.play(item, url: stream.url) }
        }
    }
}

func time(_ seconds: Double) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
}

struct DownloadsView: View {
    @Environment(Store.self) private var store
    var body: some View {
        let list = store.records.values
            .filter { $0.localURL != nil || store.progress[$0.id] != nil }
            .sorted { $0.item.label.localizedStandardCompare($1.item.label) == .orderedAscending }
        List(list) { ItemRow(item: $0.item, title: $0.item.label) }
            .overlay { if list.isEmpty { ContentUnavailableView("No downloads", systemImage: "arrow.down.circle") } }
            .navigationTitle("Downloads")
    }
}

struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var link = ""
    var body: some View {
        @Bindable var store = store
        Form {
            Section("TMDB") {
                SecureField("API key or read access token", text: $store.tmdbKey)
                Text("This product uses the TMDB API but is not endorsed or certified by TMDB.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(store.links, id: \.self) { Text($0).font(.callout.monospaced()) }
                    .onDelete { store.links.remove(atOffsets: $0) }
                    .onMove { store.links.move(fromOffsets: $0, toOffset: $1) }
                TextField("https://example.com/{id}", text: $link)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Add link") {
                    let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty, !store.links.contains(value) { store.links.append(value) }
                    link = ""
                }
            } header: {
                Text("Source links (tried in order)")
            } footer: {
                Text("The TMDB ID is added to the end (series: /id/season/episode), or use {id}, {season}, {episode}.")
            }
            Section("Stats") {
                LabeledContent("Total watch time", value: time(store.records.values.reduce(0) { $0 + $1.watched }))
            }
        }
        .navigationTitle("Settings")
        .toolbar { EditButton() }
    }
}
