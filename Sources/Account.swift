import SwiftUI
import AuthenticationServices
import CryptoKit
import UIKit

private let backend = "https://txfquafxzkvubhglwyik.supabase.co"
// Publishable key: safe to ship, row level security limits every user to their own rows.
private let publicKey = "sb_publishable_OvdkwRe7LgRRXw9qUNnQPA_aWh1mCUc"

struct Session: Codable {
    var access: String
    var refresh: String
    var expires: Double
    var user: String
    var email: String
}

private struct Token: Decodable {
    struct User: Decodable { let id: String; let email: String? }
    let access_token: String?
    let refresh_token: String?
    let expires_in: Double?
    let user: User?
    var session: Session? {
        guard let access_token, let refresh_token, let user else { return nil }
        return Session(access: access_token, refresh: refresh_token,
                       expires: Date().timeIntervalSince1970 + (expires_in ?? 3600),
                       user: user.id, email: user.email ?? "Signed in")
    }
}

private struct Row: Codable {
    let user_id: String
    let kind: String
    let key: String
    let data: String
    let updated: Double
}

/// What this device and the account agreed on last time, to tell which side changed.
private struct Base: Codable {
    var user: String
    var positions: [String: Double] = [:]
    var watched: [String: Double] = [:]
    var sources: String?
    var watchlist: String?
    var tmdb: String?
}

private struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

private func encode<T: Encodable>(_ value: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
}

private func decode<T: Decodable>(_ text: String) -> T? {
    try? JSONDecoder().decode(T.self, from: Data(text.utf8))
}

private func send(_ path: String, method: String = "GET", body: Data? = nil,
                  token: String? = nil, prefer: String? = nil) async throws -> Data {
    var request = URLRequest(url: URL(string: backend + path)!, timeoutInterval: 20)
    request.httpMethod = method
    request.httpBody = body
    request.setValue(publicKey, forHTTPHeaderField: "apikey")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let message = ["msg", "error_description", "message", "error"].compactMap { json?[$0] as? String }.first
        throw APIError(status: status, message: message ?? "Server error \(status)")
    }
    return data
}

private enum Keychain {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: "reelbox.session"]
    static func load() -> Session? {
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData as String: true]) { _, new in new }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }
    static func save(_ session: Session?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        let item = query.merging([kSecValueData as String: data,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]) { _, new in new }
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Optional account. The app works fully without one.
@MainActor @Observable final class Account {
    static let shared = Account()
    private(set) var session = Keychain.load() {
        didSet { Keychain.save(session) }
    }
    private(set) var providers: [String] = []
    private(set) var lastSync: Date?
    var status: String?
    /// Watch time from the account's other devices, per item.
    private var others = UserDefaults.standard.dictionary(forKey: "otherWatched") as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(others, forKey: "otherWatched") }
    }
    @ObservationIgnored private var running: Task<Void, Never>?

    func watched(_ key: String) -> Double {
        (Store.shared.records[key]?.watched ?? 0) + (others[key] ?? 0)
    }
    var totalWatched: Double {
        Store.shared.records.values.reduce(0) { $0 + $1.watched } + others.values.reduce(0, +)
    }

    // MARK: Sign in

    func loadProviders() async {
        struct Settings: Decodable { let external: [String: Bool] }
        guard let data = try? await send("/auth/v1/settings"),
              let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return }
        providers = ["apple", "google"].filter { settings.external[$0] == true }
    }

    func signIn(email: String, password: String, create: Bool) async {
        status = nil
        do {
            let path = create ? "/auth/v1/signup" : "/auth/v1/token?grant_type=password"
            let data = try await send(path, method: "POST", body: Data(encode(["email": email, "password": password]).utf8))
            if let new = try JSONDecoder().decode(Token.self, from: data).session {
                session = new
                await sync()
            } else {
                status = "Check your email to confirm the account, then sign in."
            }
        } catch {
            status = error.localizedDescription
        }
    }

    func signIn(provider: String, web: WebAuthenticationSession) async {
        status = nil
        let verifier = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var url = URLComponents(string: backend + "/auth/v1/authorize")!
        url.queryItems = [URLQueryItem(name: "provider", value: provider),
                          URLQueryItem(name: "redirect_to", value: "reelbox://auth"),
                          URLQueryItem(name: "code_challenge", value: challenge),
                          URLQueryItem(name: "code_challenge_method", value: "s256")]
        do {
            let callback = try await web.authenticate(using: url.url!, callbackURLScheme: "reelbox")
            guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "code" })?.value else {
                status = "Sign in failed."
                return
            }
            let data = try await send("/auth/v1/token?grant_type=pkce", method: "POST",
                                      body: Data(encode(["auth_code": code, "code_verifier": verifier]).utf8))
            session = try JSONDecoder().decode(Token.self, from: data).session
            await sync()
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            status = error.localizedDescription
        }
    }

    func signOut() async {
        await sync()
        if let token = session?.access {
            // Local scope: other devices stay signed in.
            _ = try? await send("/auth/v1/logout?scope=local", method: "POST", token: token)
        }
        session = nil
        others = [:]
        lastSync = nil
        status = nil
    }

    private func accessToken() async throws -> String? {
        guard let current = session else { return nil }
        if current.expires > Date().timeIntervalSince1970 + 60 { return current.access }
        do {
            let data = try await send("/auth/v1/token?grant_type=refresh_token", method: "POST",
                                      body: Data(encode(["refresh_token": current.refresh]).utf8))
            session = try JSONDecoder().decode(Token.self, from: data).session
        } catch let error as APIError where [400, 401, 403].contains(error.status) {
            session = nil
            status = "Your session expired. Sign in again."
        }
        return session?.access
    }

    func tv(_ body: [String: String]) async throws -> Data {
        guard let token = try await accessToken() else { throw APIError(status: 401, message: "Sign in first.") }
        return try await send("/functions/v1/reelbox-tv", method: "POST", body: Data(encode(body).utf8), token: token)
    }

    // MARK: Sync

    /// Callers share one run, so two syncs never overlap.
    func sync() async {
        if let running { return await running.value }
        let task = Task { await run() }
        running = task
        await task.value
        running = nil
    }

    private func run() async {
        guard session != nil else { return }
        do {
            guard let token = try await accessToken(), let user = session?.user else { return }
            var rows: [Row] = []
            while true {
                let data = try await send("/rest/v1/reelbox_sync?select=*&order=kind,key&limit=1000&offset=\(rows.count)", token: token)
                let page = try JSONDecoder().decode([Row].self, from: data)
                rows += page
                if page.count < 1000 { break }
            }
            guard session?.user == user else { return }
            let (push, base) = merge(rows, user: user)
            if !push.isEmpty {
                _ = try await send("/rest/v1/reelbox_sync?on_conflict=user_id,kind,key", method: "POST",
                                   body: try JSONEncoder().encode(push), token: token,
                                   prefer: "resolution=merge-duplicates,return=minimal")
            }
            UserDefaults.standard.set(encode(base), forKey: "syncBase")
            lastSync = .now
            status = nil
        } catch {
            status = "Sync failed: \(error.localizedDescription)"
        }
    }

    /// Applies the account's changes to this device and returns the rows to upload.
    private func merge(_ rows: [Row], user: String) -> ([Row], Base) {
        let store = Store.shared
        var base: Base = UserDefaults.standard.string(forKey: "syncBase").flatMap { decode($0) } ?? Base(user: user)
        if base.user != user { base = Base(user: user) }
        var push: [Row] = []
        let now = Date().timeIntervalSince1970
        func upload(_ kind: String, _ key: String, _ data: String, _ updated: Double) {
            push.append(Row(user_id: user, kind: kind, key: key, data: data, updated: updated))
        }

        // Resume positions.
        let cloud = Dictionary(rows.filter { $0.kind == "record" }.map { ($0.key, $0) }) { first, _ in first }
        for key in Set(cloud.keys).union(store.records.keys) {
            let local = store.records[key]
            let remote: Record? = cloud[key].flatMap { decode($0.data) }
            if let local, local.position > 1,
               abs(local.position - (base.positions[key] ?? -100)) > 1,
               local.updated >= (remote?.updated ?? .distantPast) {
                var shared = local
                shared.watched = 0
                shared.file = nil
                shared.downloaded = false
                upload("record", key, encode(shared), local.updated.timeIntervalSince1970)
                base.positions[key] = local.position
            } else if let remote {
                if local?.position != remote.position {
                    store.update(remote.item) {
                        $0.position = remote.position
                        $0.duration = remote.duration
                        $0.updated = remote.updated
                    }
                }
                base.positions[key] = remote.position
            }
        }

        // Watch time: every device only writes its own counter, so totals add up.
        let device = UserDefaults.standard.string(forKey: "deviceID") ?? UUID().uuidString
        UserDefaults.standard.set(device, forKey: "deviceID")
        var totals: [String: Double] = [:]
        for row in rows where row.kind == "watch" {
            let parts = row.key.split(separator: "|").map(String.init)
            guard parts.count == 2, parts[1] != device else { continue }
            totals[parts[0], default: 0] += Double(row.data) ?? 0
        }
        others = totals
        for (key, record) in store.records where record.watched > 0 && record.watched != base.watched[key] {
            upload("watch", key + "|" + device, String(record.watched), now)
            base.watched[key] = record.watched
        }

        // Sources.
        let sources = combine(store.sources, rows.first { $0.kind == "sources" }, base.sources) { $0.movie + "\n" + $0.series }
        if encode(sources.value) != encode(store.sources) { store.sources = sources.value }
        if sources.push { upload("sources", "all", encode(sources.value), now) }
        base.sources = encode(sources.value)

        // My List.
        let list = Watchlist.shared
        let saved = combine(list.items, rows.first { $0.kind == "watchlist" }, base.watchlist) { "\($0.kind)-\($0.id)" }
        if encode(saved.value) != encode(list.items) {
            list.items.forEach { list.toggle($0) }
            saved.value.reversed().forEach { list.toggle($0) }
        }
        if saved.push { upload("watchlist", "all", encode(saved.value), now) }
        base.watchlist = encode(list.items)

        // TMDB key, so a TV never has to type it.
        let remoteKey = rows.first { $0.kind == "settings" && $0.key == "tmdb" }?.data
        if let remoteKey, !remoteKey.isEmpty, store.tmdbKey.isEmpty || store.tmdbKey == base.tmdb {
            store.tmdbKey = remoteKey
        } else if !store.tmdbKey.isEmpty, store.tmdbKey != remoteKey {
            upload("settings", "tmdb", store.tmdbKey, now)
        }
        base.tmdb = store.tmdbKey

        return (push, base)
    }

    /// First sync keeps both sides; afterwards a local edit wins, otherwise the account does.
    private func combine<T: Codable>(_ local: [T], _ row: Row?, _ base: String?,
                                     id: (T) -> String) -> (value: [T], push: Bool) {
        guard let row, let remote: [T] = decode(row.data) else { return (local, !local.isEmpty) }
        if let base {
            return encode(local) == base ? (remote, false) : (local, encode(local) != row.data)
        }
        var seen = Set<String>()
        let both = (remote + local).filter { seen.insert(id($0)).inserted }
        return (both, encode(both) != row.data)
    }
}

/// Syncs on launch, every 30 seconds while open, and when leaving the app.
struct AutoSync: ViewModifier {
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content
            .task(id: phase) {
                while phase == .active, !Task.isCancelled {
                    await Account.shared.sync()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .onChange(of: phase) {
                guard phase == .background else { return }
                let id = UIApplication.shared.beginBackgroundTask()
                Task {
                    await Account.shared.sync()
                    UIApplication.shared.endBackgroundTask(id)
                }
            }
    }
}

struct AccountSection: View {
    var body: some View {
        let account = Account.shared
        Section("Account") {
            if let session = account.session {
                LabeledContent("Signed in", value: session.email)
                if let date = account.lastSync {
                    LabeledContent("Last sync", value: date.formatted(date: .omitted, time: .shortened))
                }
                Button("Sync now") { Task { await account.sync() } }
                Button("Sign out", role: .destructive) { Task { await account.signOut() } }
                if let status = account.status { Text(status).font(.caption).foregroundStyle(.secondary) }
            } else {
                NavigationLink("Sign in to sync") { SignInView() }
                Text("Optional. Reelbox works without an account.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct SignInView: View {
    @Environment(\.webAuthenticationSession) private var web
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    var body: some View {
        let account = Account.shared
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password)
            } footer: {
                Text("Syncs your sources, My List, watch time and resume positions. What is already on this device is added to the account.")
            }
            Section {
                Button("Sign in") { run { await account.signIn(email: email, password: password, create: false) } }
                Button("Create account") { run { await account.signIn(email: email, password: password, create: true) } }
            }
            .disabled(email.isEmpty || password.count < 6 || busy)
            if !account.providers.isEmpty {
                Section {
                    ForEach(account.providers, id: \.self) { provider in
                        Button("Continue with \(provider.capitalized)") {
                            run { await account.signIn(provider: provider, web: web) }
                        }
                    }
                }
                .disabled(busy)
            }
            if busy { ProgressView() }
            if let status = account.status { Text(status).foregroundStyle(.secondary) }
        }
        .navigationTitle("Account")
        .task { await account.loadProviders() }
        .onChange(of: account.session?.user) { if account.session != nil { dismiss() } }
    }
    private func run(_ action: @escaping () async -> Void) {
        busy = true
        Task {
            await action()
            busy = false
        }
    }
}


struct ProfileView: View {
    @Environment(Store.self) private var store

    private var recent: [Record] {
        store.records.values
            .filter { $0.position > 5 && $0.fraction < 0.95 }
            .sorted { $0.updated > $1.updated }
    }

    private var backdrop: URL? {
        recent.first?.item.media.poster ?? Watchlist.shared.items.first?.poster
    }

    var body: some View {
        let account = Account.shared

        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                identityCard(account)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    statCard(value: time(account.totalWatched), title: "WATCH TIME", icon: "clock")
                    statCard(value: "\(Watchlist.shared.items.count)", title: "MY LIST", icon: "bookmark")
                    statCard(value: "\(store.sources.count)", title: "SOURCES", icon: "play.rectangle")
                }

                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeading("Pick up where you left off", detail: "CONTINUE WATCHING")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(recent) { record in
                                    MediaLink(media: record.item.media) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Poster(media: record.item.media)
                                                .overlay(alignment: .bottom) {
                                                    ProgressView(value: record.fraction)
                                                        .tint(amber)
                                                        .padding(.horizontal, 8)
                                                        .padding(.bottom, 8)
                                                }
                                            Text(record.item.label)
                                                .font(.caption.weight(.semibold))
                                                .lineLimit(1)
                                            Text("Resume at \(time(record.position))")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(width: 116)
                                    }
                                }
                            }
                            .padding(.horizontal, 1)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        sectionHeading("My List", detail: "SAVED FOR LATER")
                        Spacer()
                        Text("\(Watchlist.shared.items.count)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if Watchlist.shared.items.isEmpty {
                        emptyCard(icon: "bookmark", title: "Your watchlist is waiting", message: "Save films and series and they’ll show up here.")
                    } else {
                        PosterRow(items: Watchlist.shared.items)
                            .padding(.horizontal, -16)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    sectionHeading("App settings", detail: "REELBOX PREFERENCES")
                    HStack(spacing: 14) {
                        Image(systemName: "gearshape.fill")
                            .font(.title2)
                            .foregroundStyle(amber)
                            .frame(width: 46, height: 46)
                            .background(amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("TMDB, sources and playback")
                                .font(.subheadline.weight(.semibold))
                            Text(store.sources.isEmpty ? "Configure your library and preferences" : "\(store.sources.count) source\(store.sources.count == 1 ? "" : "s") configured · Manage settings")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        NavigationLink {
                            SettingsView()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 34)
                                .background(.white.opacity(0.07), in: Circle())
                        }
                    }
                    .padding(15)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                }

                accountControls(account)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background { Ambient(url: backdrop) }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if account.session != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await account.sync() }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityLabel("Sync now")
                }
            }
        }
    }

    private func identityCard(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(
                        LinearGradient(colors: [amber, amber.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    Text(account.session?.email.prefix(1).uppercased() ?? "R")
                        .font(.title.weight(.heavy))
                        .foregroundStyle(.black)
                }
                .frame(width: 58, height: 58)
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))

                VStack(alignment: .leading, spacing: 5) {
                    Text(account.session?.email ?? "Welcome to Reelbox")
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(account.session == nil ? .white.opacity(0.35) : Color.green)
                            .frame(width: 6, height: 6)
                        Text(account.session == nil ? "GUEST PROFILE" : "REELBOX MEMBER")
                            .font(.caption2.weight(.bold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)

            if account.session == nil {
                Text("Your films, watch progress and sources — together on every device.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                NavigationLink {
                    SignInView()
                } label: {
                    Label("Sign in or create account", systemImage: "arrow.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(amber, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(Press())
            } else {
                HStack {
                    Label("Cloud sync", systemImage: "checkmark.icloud")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(account.lastSync.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Ready to sync")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: 26)
                .fill(.ultraThinMaterial)
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(amber.opacity(0.16))
                        .frame(width: 150, height: 150)
                        .blur(radius: 35)
                        .offset(x: 35, y: -65)
                        .allowsHitTesting(false)
                }
        }
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.14)))
    }

    private func statCard(value: String, title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(amber)
            Text(value)
                .font(.headline.weight(.heavy))
                .fontWidth(.condensed)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .contentTransition(.numericText())
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.1)))
    }

    private func sectionHeading(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundStyle(amber)
            Text(title)
                .font(.title3.weight(.heavy))
                .fontWidth(.expanded)
        }
    }

    private func emptyCard(icon: String, title: String, message: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(amber)
                .frame(width: 44, height: 44)
                .background(amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func accountControls(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Account", detail: "PREFERENCES")
            if account.session != nil {
                VStack(spacing: 0) {
                    HStack {
                        Label("Last synced", systemImage: "icloud")
                            .font(.subheadline)
                        Spacer()
                        Text(account.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? "Not synced yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(15)
                    if let status = account.status {
                        Divider().overlay(.white.opacity(0.12))
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(15)
                    }
                }
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.1)))

                NavigationLink { TVPairView() } label: {
                    Label("Connect a TV", systemImage: "tv")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(15)
                        .background(amber.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(Press())

                Button(role: .destructive) {
                    Task { await account.signOut() }
                } label: {
                    Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(15)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(Press())
            } else {
                Text("Reelbox works great without an account. Sign in whenever you want to sync your library.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
            }
        }
    }
}
