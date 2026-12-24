import pathlib

def patch(path, old, new):
    file = pathlib.Path(path)
    text = file.read_text()
    assert text.count(old) == 1, (path, old)
    file.write_text(text.replace(old, new))

A = "Sources/Account.swift"
patch(A, "    var watchlist: String?\n}", "    var watchlist: String?\n    var tmdb: String?\n}")
patch(A, '["msg", "error_description", "message"]', '["msg", "error_description", "message", "error"]')
patch(A, "        base.watchlist = encode(list.items)\n", '''        base.watchlist = encode(list.items)

        // TMDB key, so a TV never has to type it.
        let remoteKey = rows.first { $0.kind == "settings" && $0.key == "tmdb" }?.data
        if let remoteKey, !remoteKey.isEmpty, store.tmdbKey.isEmpty || store.tmdbKey == base.tmdb {
            store.tmdbKey = remoteKey
        } else if !store.tmdbKey.isEmpty, store.tmdbKey != remoteKey {
            upload("settings", "tmdb", store.tmdbKey, now)
        }
        base.tmdb = store.tmdbKey
''')
patch(A, "    // MARK: Sync\n", '''    func tv(_ body: [String: String]) async throws -> Data {
        guard let token = try await accessToken() else { throw APIError(status: 401, message: "Sign in first.") }
        return try await send("/functions/v1/reelbox-tv", method: "POST", body: Data(encode(body).utf8), token: token)
    }

    // MARK: Sync
''')
patch(A, '''                Button(role: .destructive) {
                    Task { await account.signOut() }''', '''                NavigationLink { TVPairView() } label: {
                    Label("Connect a TV", systemImage: "tv")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(15)
                        .background(amber.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(Press())

                Button(role: .destructive) {
                    Task { await account.signOut() }''')
patch("Sources/App.swift", ".modifier(AutoSync())\n", ".modifier(AutoSync())\n            .modifier(TVLink())\n")
