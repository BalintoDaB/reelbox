import SwiftUI
import AVFoundation

let amber = Color(red: 1, green: 0.62, blue: 0.18)

@main struct ReelboxApp: App {
    @State private var store = Store.shared
    init() { Downloads.shared.restore() }
    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Home", systemImage: "house") { NavigationStack { HomeView() } }
                Tab("Discover", systemImage: "sparkles") { NavigationStack { DiscoverView() } }
                Tab("Downloads", systemImage: "arrow.down.circle") { NavigationStack { DownloadsView() } }
                Tab("Profile", systemImage: "person.crop.circle") { NavigationStack { ProfileView() } }
                Tab(role: .search) { NavigationStack { SearchView() } }
            }
            .environment(store)
            .preferredColorScheme(.dark)
            .tint(amber)
            .modifier(AutoSync())
            .modifier(TVLink())
            .alert(store.message ?? "", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {}
        }
    }
}

/// Blurred artwork that lights the screen behind the content.
struct Ambient: View {
    let url: URL?
    private let base = Color(red: 0.07, green: 0.06, blue: 0.09)
    var body: some View {
        base
            // A warm glow, so screens without artwork are never flat black.
            .overlay {
                RadialGradient(colors: [amber.opacity(0.28), .clear], center: .topTrailing, startRadius: 0, endRadius: 520)
            }
            .overlay {
                RadialGradient(colors: [Color(red: 0.42, green: 0.2, blue: 0.55).opacity(0.25), .clear], center: .leading, startRadius: 0, endRadius: 460)
            }
            .overlay {
                AsyncImage(url: url, transaction: Transaction(animation: .smooth(duration: 0.8))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill().blur(radius: 50).opacity(0.6).transition(.opacity)
                    }
                }
                .id(url)
                .transition(.opacity)
            }
            .clipped()
            .overlay(LinearGradient(colors: [.clear, base.opacity(0.92)], startPoint: .center, endPoint: .bottom))
            .ignoresSafeArea()
            .animation(.smooth(duration: 0.8), value: url)
    }
}

struct Poster: View {
    let media: Media
    var body: some View {
        Color.white.opacity(0.08)
            .aspectRatio(2/3, contentMode: .fit)
            .overlay {
                AsyncImage(url: media.poster, transaction: Transaction(animation: .easeOut)) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { Image(systemName: "film").foregroundStyle(.secondary) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.18)))
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// A link that zooms its artwork into the detail screen.
struct MediaLink<Content: View>: View {
    let media: Media
    @ViewBuilder let content: Content
    @Namespace private var space
    var body: some View {
        NavigationLink {
            DetailView(media: media).navigationTransition(.zoom(sourceID: media.id, in: space))
        } label: {
            content.matchedTransitionSource(id: media.id, in: space)
        }
        .buttonStyle(Press())
    }
}

struct MediaGrid: View {
    let items: [Media]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 14, alignment: .top)], spacing: 20) {
            ForEach(items, id: \.self) { media in
                MediaLink(media: media) {
                    VStack(alignment: .leading) {
                        Poster(media: media)
                        Text(media.label).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(media.year).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .scrollTransition { view, phase in
                    view.opacity(phase.isIdentity ? 1 : 0.4).scaleEffect(phase.isIdentity ? 1 : 0.9)
                }
            }
        }
        .padding(.horizontal)
    }
}

/// The floating cover carousel: side posters tilt away and the centre one hovers.
struct Carousel: View {
    let items: [Media]
    @Binding var focus: Media?
    @State private var width: CGFloat = 390
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let card = min(width * 0.58, 260)
        let lift: CGFloat = reduceMotion ? 0 : 6
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: -8) {
                    ForEach(items, id: \.self) { media in
                        MediaLink(media: media) {
                            Poster(media: media)
                                .shadow(color: amber.opacity(focus == media ? 0.45 : 0), radius: 24)
                                .shadow(color: .black.opacity(0.6), radius: 18, y: 16)
                        }
                        .frame(width: card)
                        .scrollTransition(.interactive, axis: .horizontal) { view, phase in
                            view.scaleEffect(1 - abs(phase.value) * 0.2)
                                .rotation3DEffect(.degrees(phase.value * -38), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                                .brightness(-abs(phase.value) * 0.25)
                        }
                        .zIndex(focus == media ? 1 : 0)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 28)
            }
            .frame(height: card * 1.5 + 56)
            .contentMargins(.horizontal, max((width - card) / 2, 0), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $focus)
            .scrollClipDisabled()
            .phaseAnimator([false, true]) { view, up in
                view.offset(y: up ? -lift : lift)
            } animation: { _ in .easeInOut(duration: 2.6) }

            Text(focus?.label ?? " ")
                .font(.title2.weight(.heavy)).fontWidth(.expanded)
                .lineLimit(1).contentTransition(.numericText())
            Text(focus?.year ?? " ").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 0)
        .animation(.snappy, value: focus)
        .sensoryFeedback(.selection, trigger: focus)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

struct Heading: View {
    let text: String
    var body: some View {
        Text(text).font(.title3.bold()).fontWidth(.expanded).padding(.horizontal)
    }
}

struct HomeView: View {
    @Environment(Store.self) private var store
    @State private var trending: [Media] = []
    @State private var focus: Media?
    @State private var error = false
    private var resume: [Record] {
        store.records.values.filter { $0.position > 5 && $0.fraction < 0.95 }.sorted { $0.updated > $1.updated }
    }
    private var lastWatched: Media? {
        store.records.values.filter { $0.position > 5 }.max { $0.updated < $1.updated }?.item.media
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if store.tmdbKey.isEmpty || error {
                    ContentUnavailableView("Add your TMDB key", systemImage: "key", description: Text("Paste a valid key in Settings, then pull to refresh."))
                }
                if !trending.isEmpty {
                    Carousel(items: Array(trending.prefix(8)), focus: $focus)
                }
                if !resume.isEmpty {
                    Heading(text: "Continue watching")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(resume) { record in
                                MediaLink(media: record.item.media) {
                                    VStack(spacing: 6) {
                                        Poster(media: record.item.media)
                                        ProgressView(value: record.fraction)
                                        Text(record.item.label).font(.caption).lineLimit(1)
                                    }
                                    .frame(width: 120)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                if !Watchlist.shared.items.isEmpty {
                    Heading(text: "My List")
                    PosterRow(items: Watchlist.shared.items)
                }
                if let last = lastWatched, !store.tmdbKey.isEmpty {
                    ShelfRow(shelf: Shelf(title: "Because you watched \(last.label)", path: "\(last.kind)/\(last.id)/recommendations"))
                }
                if trending.count > 8 {
                    Heading(text: "Trending this week")
                    MediaGrid(items: Array(trending.dropFirst(8)))
                }
            }
        }
        .background { Ambient(url: focus?.poster) }
        .navigationTitle("Reelbox")
        .task(id: store.tmdbKey) { await load() }
        .refreshable { await load() }
    }
    private func load() async {
        guard !store.tmdbKey.isEmpty else { return }
        do {
            trending = try await TMDB.list("trending/all/week")
            error = false
            if focus == nil { focus = trending.dropFirst().first }
        } catch { self.error = true }
    }
}

struct SearchView: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var results: [Media] = []
    @State private var trending: [Media] = []
    @State private var searched = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if store.tmdbKey.isEmpty {
                    ContentUnavailableView("Add your TMDB key", systemImage: "key", description: Text("Paste it in Settings to start searching."))
                } else if query.isEmpty {
                    // Something to browse before typing.
                    if !trending.isEmpty {
                        Heading(text: "Trending today")
                        MediaGrid(items: trending)
                    }
                } else if results.isEmpty && searched == query {
                    ContentUnavailableView.search(text: query)
                } else {
                    MediaGrid(items: results)
                }
            }
            .padding(.vertical)
        }
        .background { Ambient(url: (query.isEmpty ? trending : results).first?.poster) }
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Movies and series")
        .task(id: store.tmdbKey) {
            guard !store.tmdbKey.isEmpty else { return }
            trending = (try? await TMDB.list("trending/all/day")) ?? []
        }
        .task(id: query) {
            guard !query.isEmpty else { results = []; searched = ""; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            if let found = try? await TMDB.list("search/multi", query: ["query": query]) {
                withAnimation(.smooth) { results = found; searched = query }
            }
        }
    }
}

struct DetailView: View {
    let media: Media
    @State private var seasons: [Season] = []
    @State private var season: Int?
    @State private var episodes: [Episode] = []
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                TiltPoster(media: media)
                    .frame(maxWidth: .infinity)
                Text(media.label).font(.title.weight(.heavy)).fontWidth(.expanded)
                Text(media.year).foregroundStyle(.secondary)
                Text(media.overview ?? "").foregroundStyle(.white.opacity(0.8))
                if media.kind == "movie" {
                    card(ItemRow(item: Item(media: media), title: "Play movie"))
                } else {
                    Picker("Season", selection: $season) {
                        ForEach(seasons, id: \.self) { Text($0.name).tag(Int?.some($0.season_number)) }
                    }
                    .buttonStyle(.glass)
                    ForEach(episodes, id: \.self) { episode in
                        card(ItemRow(item: Item(media: media, season: season, episode: episode.episode_number),
                                     title: "\(episode.episode_number). \(episode.name)"))
                    }
                }
                ShelfRow(shelf: Shelf(title: "More like this", path: "\(media.kind)/\(media.id)/recommendations"))
                    .padding(.horizontal, -16)
            }
            .padding()
        }
        .background { Ambient(url: media.poster) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("My List", systemImage: Watchlist.shared.contains(media) ? "bookmark.fill" : "bookmark") {
                Watchlist.shared.toggle(media)
            }
        }
        .task {
            guard media.kind == "tv", seasons.isEmpty,
                  let show: Show = try? await TMDB.get("tv/\(media.id)") else { return }
            seasons = show.seasons
            season = (seasons.first { $0.season_number > 0 } ?? seasons.first)?.season_number
        }
        .task(id: season) {
            episodes = []
            guard let season, let detail: SeasonDetail = try? await TMDB.get("tv/\(media.id)/season/\(season)") else { return }
            withAnimation(.smooth) { episodes = detail.episodes }
        }
    }
    private func card(_ row: ItemRow) -> some View {
        row.padding(16).glassEffect(.regular, in: .rect(cornerRadius: 22))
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
                    Image(systemName: "play.circle.fill").font(.largeTitle)
                    VStack(alignment: .leading) {
                        Text(title).foregroundStyle(.primary)
                        if let record, record.position > 5 {
                            ProgressView(value: record.fraction)
                            Text("Resume at \(time(record.position)), watched \(time(Account.shared.watched(item.key)))")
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
            Player.shared.play(item, asset: AVURLAsset(url: local))
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            guard let stream = await Resolver.resolve(item) else {
                store.message = store.sources.isEmpty ? "Add a source in Settings first." : "None of your sources returned a playable stream."
                return
            }
            if download {
                Downloads.shared.start(item, stream)
            } else {
                Player.shared.play(item, asset: await CastProxy.shared.asset(for: stream))
            }
        }
    }
}

func time(_ seconds: Double) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
}

private struct DownloadGroup: Identifiable {
    let id: String
    let title: String
    let records: [Record]
}

struct DownloadsView: View {
    @Environment(Store.self) private var store
    @State private var expanded: Set<String> = []

    var body: some View {
        let list = store.records.values
            .filter { $0.localURL != nil || store.progress[$0.id] != nil }
            .sorted { $0.item.label.localizedStandardCompare($1.item.label) == .orderedAscending }
        let completed = list.filter { $0.localURL != nil }.count
        let active = list.count - completed

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("YOUR OFFLINE LIBRARY")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.7)
                        .foregroundStyle(amber)
                    Text("Downloads")
                        .font(.largeTitle.weight(.heavy))
                        .fontWidth(.expanded)
                    Text("Your favourites, ready whenever you are.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)

                HStack(spacing: 10) {
                    downloadStat(value: "\(completed)", title: "DOWNLOADED", icon: "checkmark.circle.fill")
                    downloadStat(value: "\(active)", title: "IN PROGRESS", icon: "arrow.down.circle.fill")
                    downloadStat(value: "\(list.count)", title: "TOTAL", icon: "film.stack")
                }

                if list.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(amber)
                            .frame(width: 76, height: 76)
                            .background(amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 24))
                        Text("Nothing queued up")
                            .font(.title3.weight(.bold))
                        Text("Download a movie or episode from its detail page and it’ll be waiting here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 38)
                    .padding(.horizontal, 24)
                    .glassEffect(.regular, in: .rect(cornerRadius: 26))
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("YOUR LIBRARY")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(1.5)
                                .foregroundStyle(amber)
                            Spacer()
                            Text("\(list.count) ITEMS")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ForEach(groups(list)) { group in
                            groupHeader(group)
                            if expanded.contains(group.id) {
                                ForEach(Array(group.records.enumerated()), id: \.element.id) { index, record in
                                    if let season = record.item.season,
                                       index == 0 || group.records[index - 1].item.season != season {
                                        Text("SEASON \(season)")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .tracking(1.5)
                                            .foregroundStyle(.secondary)
                                            .padding(.top, 4)
                                    }
                                    downloadCard(record)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .background { Ambient(url: list.first?.item.media.poster) }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.smooth(duration: 0.25), value: list.count)
    }

    // Movies share one group; every series gets its own, ordered by season and episode.
    private func groups(_ list: [Record]) -> [DownloadGroup] {
        let movies = list.filter { $0.item.season == nil }
        let shows = Dictionary(grouping: list.filter { $0.item.season != nil }) { "tv-\($0.item.media.id)" }
            .map { id, records in
                DownloadGroup(id: id, title: records[0].item.media.label, records: records.sorted {
                    ($0.item.season ?? 0, $0.item.episode ?? 0) < ($1.item.season ?? 0, $1.item.episode ?? 0)
                })
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return (movies.isEmpty ? [] : [DownloadGroup(id: "movies", title: "Movies", records: movies)]) + shows
    }

    private func groupHeader(_ group: DownloadGroup) -> some View {
        let isOpen = expanded.contains(group.id)
        let active = group.records.filter { $0.localURL == nil }.count
        let noun = group.id == "movies" ? "movie" : "episode"
        let count = "\(group.records.count) \(noun)\(group.records.count == 1 ? "" : "s")"

        return Button {
            withAnimation(.smooth(duration: 0.25)) { expanded.formSymmetricDifference([group.id]) }
        } label: {
            HStack(spacing: 13) {
                Poster(media: group.records[0].item.media)
                    .frame(width: 46)
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.title)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(active > 0 ? "\(count) · \(active) downloading" : count)
                        .font(.caption)
                        .foregroundStyle(active > 0 ? amber : .secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(12)
            .contentShape(Rectangle())
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
        }
        .buttonStyle(Press())
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }

    private func downloadStat(value: String, title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(amber)
            Text(value)
                .font(.title2.weight(.heavy))
                .fontWidth(.condensed)
                .contentTransition(.numericText())
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.7)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.1)))
    }

    private func downloadCard(_ record: Record) -> some View {
        let progress = store.progress[record.id]
        let isDownloaded = record.localURL != nil

        return HStack(spacing: 13) {
            Poster(media: record.item.media)
                .frame(width: 68)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(isDownloaded ? .green : amber, .black)
                        .padding(4)
                        .background(.black.opacity(0.75), in: Circle())
                        .offset(x: 5, y: 5)
                }

            VStack(alignment: .leading, spacing: 7) {
                Text(record.item.label)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                Text(record.item.media.year.isEmpty ? record.item.media.kind.uppercased() : record.item.media.year + " · " + record.item.media.kind.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                if isDownloaded {
                    Label("READY OFFLINE", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(.green)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("DOWNLOADING")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .tracking(0.6)
                                .foregroundStyle(amber)
                            Spacer()
                            Text("\(Int((progress ?? 0) * 100))%")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: progress ?? 0)
                            .tint(amber)
                    }
                }
            }

            Spacer(minLength: 0)

            if isDownloaded, let url = record.localURL {
                Button {
                    Player.shared.play(record.item, asset: AVURLAsset(url: url))
                } label: {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 38, height: 38)
                        .background(amber, in: Circle())
                }
                .buttonStyle(Press())
                .accessibilityLabel("Play download")
            }

            Button(role: .destructive) {
                Downloads.shared.remove(record.item)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(Press())
            .accessibilityLabel(isDownloaded ? "Delete download" : "Cancel download")
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.1)))
    }
}

struct SettingsView: View {
    @Environment(Store.self) private var store
    var body: some View {
        @Bindable var store = store
        Form {
            Section("TMDB") {
                SecureField("API key or read access token", text: $store.tmdbKey)
                Text("This product uses the TMDB API but is not endorsed or certified by TMDB.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Sources (tried in order)") {
                ForEach($store.sources) { $source in
                    NavigationLink { SourceEditor(source: $source) } label: {
                        let text = source.movie.isEmpty ? source.series : source.movie
                        Text(text.isEmpty ? "New source" : text).font(.callout.monospaced()).lineLimit(1)
                    }
                }
                .onDelete { store.sources.remove(atOffsets: $0) }
                .onMove { store.sources.move(fromOffsets: $0, toOffset: $1) }
                Button("Add source") { store.sources.append(Source()) }
            }
            Section("Stats") {
                LabeledContent("Total watch time", value: time(Account.shared.totalWatched))
            }
        }
        .navigationTitle("Settings")
        .toolbar { EditButton() }
    }
}

struct SourceEditor: View {
    @Binding var source: Source
    private let sample = Media(id: 1399, media_type: "tv")
    var body: some View {
        Form {
            field("Movie URL", $source.movie, "https://example.com/movie/{id}", Item(media: sample))
            field("Series URL", $source.series, "https://example.com/tv?id={id}&s={season}&e={episode}", Item(media: sample, season: 1, episode: 2))
            Text("Put {id} (TMDB ID), {season} and {episode} anywhere in the URL.").font(.caption).foregroundStyle(.secondary)
        }
        .navigationTitle("Source")
    }
    private func field(_ title: String, _ text: Binding<String>, _ hint: String, _ item: Item) -> some View {
        Section(title) {
            TextField(hint, text: text, axis: .vertical)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            if let url = Resolver.link(text.wrappedValue, item) {
                Text("Preview: \(url.absoluteString)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
