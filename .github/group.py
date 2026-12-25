def edit(path, pairs):
    s = open(path).read()
    for a, b in pairs:
        assert s.count(a) == 1, a
        s = s.replace(a, b)
    open(path, 'w').write(s)

edit('README.md', [(
    'In AFTVnews Downloader, enter `https://github.com/BalintoDaB/reelbox/releases/download/tv/ReelboxTV.apk`.',
    'In AFTVnews Downloader, enter the code **2685715**, or the URL `https://github.com/BalintoDaB/reelbox/releases/download/tv/ReelboxTV.apk`.')])

edit('Sources/App.swift', [
('''struct DownloadsView: View {
    @Environment(Store.self) private var store
''', '''private struct DownloadGroup: Identifiable {
    let id: String
    let title: String
    let records: [Record]
}

struct DownloadsView: View {
    @Environment(Store.self) private var store
    @State private var expanded: Set<String> = []
'''),
('''                        ForEach(list) { record in
                            downloadCard(record)
                        }''', '''                        ForEach(groups(list)) { group in
                            groupHeader(group)
                            if expanded.contains(group.id) {
                                ForEach(Array(group.records.enumerated()), id: \\.element.id) { index, record in
                                    if let season = record.item.season,
                                       index == 0 || group.records[index - 1].item.season != season {
                                        Text("SEASON \\(season)")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .tracking(1.5)
                                            .foregroundStyle(.secondary)
                                            .padding(.top, 4)
                                    }
                                    downloadCard(record)
                                }
                            }
                        }'''),
('''    private func downloadStat(''', '''    // Movies share one group; every series gets its own, ordered by season and episode.
    private func groups(_ list: [Record]) -> [DownloadGroup] {
        let movies = list.filter { $0.item.season == nil }
        let shows = Dictionary(grouping: list.filter { $0.item.season != nil }) { "tv-\\($0.item.media.id)" }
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
        let count = "\\(group.records.count) \\(noun)\\(group.records.count == 1 ? "" : "s")"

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
                    Text(active > 0 ? "\\(count) · \\(active) downloading" : count)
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

    private func downloadStat('''),
])
