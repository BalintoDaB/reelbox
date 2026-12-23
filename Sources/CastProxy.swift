import Foundation
import AVFoundation
import Network

/// Relays web-player streams through the phone. AirPlay receivers fetch video themselves
/// and don't reliably get our Referer/Cookie headers, so we add them here.
final class CastProxy: @unchecked Sendable {
    static let shared = CastProxy()
    private let queue = DispatchQueue(label: "reelbox.cast")
    private let lock = NSLock()
    private var listener: NWListener?
    private var source: Stream?
    private var urls: [String: URL] = [:]
    private var paths: [URL: String] = [:]

    /// Falls back to the direct asset if there's no Wi-Fi or the relay doesn't play.
    func asset(for stream: Stream) async -> AVURLAsset {
        guard !stream.headers.isEmpty, let ip = Self.wifiAddress, let port = await start() else { return stream.asset }
        lock.withLock { source = stream; urls = [:]; paths = [:] }
        let path = register(stream.url, stream.hls ? "m3u8" : "mp4")
        guard let url = URL(string: "http://\(ip):\(port)\(path)") else { return stream.asset }
        let relayed = AVURLAsset(url: url)
        return (try? await relayed.load(.isPlayable)) == true ? relayed : stream.asset
    }

    private func register(_ url: URL, _ ext: String) -> String {
        lock.withLock {
            if let path = paths[url] { return path }
            let path = "/\(UUID().uuidString).\(ext)"
            urls[path] = url
            paths[url] = path
            return path
        }
    }

    private func start() async -> UInt16? {
        if let listener, case .ready = listener.state { return listener.port?.rawValue }
        listener?.cancel()
        guard let new = try? NWListener(using: .tcp) else { return nil }
        listener = new
        new.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        return await withCheckedContinuation { (done: CheckedContinuation<UInt16?, Never>) in
            new.stateUpdateHandler = { [weak new] state in
                let port: UInt16?
                switch state {
                case .ready: port = new?.port?.rawValue
                case .failed, .cancelled: port = nil
                default: return
                }
                new?.stateUpdateHandler = nil
                done.resume(returning: port)
            }
            new.start(queue: queue)
        }
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, done, error in
            let buffer = buffer + (data ?? Data())
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                Task {
                    try? await serve(connection, String(decoding: buffer, as: UTF8.self))
                    connection.cancel()
                }
            } else if done || error != nil || buffer.count > 32_768 {
                connection.cancel()
            } else {
                receive(connection, buffer)
            }
        }
    }

    private func serve(_ connection: NWConnection, _ request: String) async throws {
        let lines = request.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ").map(String.init)
        guard first.count > 1 else { return }
        let (target, stream) = lock.withLock { (urls[first[1]], source) }
        guard let target, let stream else {
            return try await send(connection, head(404, ["Content-Length": "0"]))
        }
        var upstream = URLRequest(url: target)
        upstream.httpShouldHandleCookies = false
        for (field, value) in stream.headers where field != "Cookie" { upstream.setValue(value, forHTTPHeaderField: field) }
        let host = target.host ?? ""
        let cookies = stream.cookies.filter {
            let domain = $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == domain || host.hasSuffix("." + domain)
        }
        if !cookies.isEmpty {
            upstream.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        upstream.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        if first[1].hasSuffix(".m3u8") {
            let (data, response) = try await URLSession.shared.data(for: upstream)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 502
            let body = Data(rewrite(String(decoding: data, as: UTF8.self), base: response.url ?? target).utf8)
            try await send(connection, head(code, ["Content-Type": "application/vnd.apple.mpegurl", "Content-Length": String(body.count)]))
            if first[0] != "HEAD" { try await send(connection, body) }
            return
        }

        if let range = lines.first(where: { $0.lowercased().hasPrefix("range:") }) {
            upstream.setValue(range.dropFirst(6).trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "Range")
        }
        let (bytes, response) = try await URLSession.shared.bytes(for: upstream)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { return }
        var headers: [String: String] = [:]
        for field in ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"] {
            headers[field] = http.value(forHTTPHeaderField: field)
        }
        try await send(connection, head(http.statusCode, headers))
        if first[0] == "HEAD" { return }
        var chunk = Data()
        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count >= 65_536 {
                try await send(connection, chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        if !chunk.isEmpty { try await send(connection, chunk) }
    }

    /// Points every URI in a playlist back at the relay.
    private func rewrite(_ text: String, base: URL) -> String {
        var nextIsPlaylist = false
        func relay(_ value: String, _ playlist: Bool) -> String {
            guard let url = URL(string: value, relativeTo: base)?.absoluteURL,
                  url.scheme?.hasPrefix("http") == true else { return value }
            let ext = url.pathExtension.lowercased()
            if playlist || ext == "m3u8" { return register(url, "m3u8") }
            return register(url, ["m4s", "mp4", "aac", "vtt", "key"].contains(ext) ? ext : "ts")
        }
        return text.components(separatedBy: .newlines).map { line -> String in
            if line.isEmpty { return line }
            if !line.hasPrefix("#") {
                defer { nextIsPlaylist = false }
                return relay(line, nextIsPlaylist)
            }
            if line.hasPrefix("#EXT-X-STREAM-INF") { nextIsPlaylist = true }
            guard let start = line.range(of: "URI=\""),
                  let end = line[start.upperBound...].firstIndex(of: "\"") else { return line }
            var out = line
            let playlist = line.hasPrefix("#EXT-X-MEDIA:") || line.hasPrefix("#EXT-X-I-FRAME")
            out.replaceSubrange(start.upperBound..<end, with: relay(String(line[start.upperBound..<end]), playlist))
            return out
        }.joined(separator: "\n")
    }

    private func head(_ code: Int, _ headers: [String: String]) -> Data {
        let fields = headers.map { "\($0.key): \($0.value)\r\n" }.joined()
        return Data("HTTP/1.1 \(code) \(code < 300 ? "OK" : "Error")\r\n\(fields)Connection: close\r\n\r\n".utf8)
    }

    private func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    private static var wifiAddress: String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = pointer?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name) == "en0" else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: name)
            }
        }
        return nil
    }
}
