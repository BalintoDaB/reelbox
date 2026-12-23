import AVKit
import UIKit

final class Player {
    static let shared = Player()
    private var timer: Timer?

    func play(_ item: Item, asset: AVURLAsset) {
        guard var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true

        let screen = AVPlayerViewController()
        screen.player = player
        screen.allowsPictureInPicturePlayback = false
        screen.showsPlaybackControls = true

        // AVPlayerViewController's AirPlay control is not consistently visible for every
        // embedded stream. Add the system route picker explicitly to the player overlay.
        if let overlay = screen.contentOverlayView {
            let routePicker = AVRoutePickerView()
            routePicker.translatesAutoresizingMaskIntoConstraints = false
            routePicker.tintColor = .white
            routePicker.activeTintColor = .systemOrange
            routePicker.prioritizesVideoDevices = true
            routePicker.accessibilityLabel = "AirPlay"
            overlay.addSubview(routePicker)
            NSLayoutConstraint.activate([
                routePicker.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 12),
                routePicker.trailingAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                routePicker.widthAnchor.constraint(equalToConstant: 44),
                routePicker.heightAnchor.constraint(equalToConstant: 44)
            ])
        }

        let saved = Store.shared.records[item.key]
        if let saved, saved.position > 5, saved.fraction < 0.95 {
            player.seek(to: CMTime(seconds: saved.position, preferredTimescale: 600))
        }
        top.present(screen, animated: true) { player.play() }

        var last = Date()
        var pending = 0.0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak screen] timer in
            let now = Date()
            if player.timeControlStatus == .playing { pending += min(now.timeIntervalSince(last), 2) }
            last = now
            let closed = screen == nil || screen?.presentingViewController == nil || screen?.isBeingDismissed == true
            let position = player.currentTime().seconds
            let duration = player.currentItem?.duration.seconds ?? 0
            if position.isFinite, position > 1 {
                Store.shared.update(item) {
                    $0.position = position
                    if duration.isFinite { $0.duration = duration }
                    $0.watched += pending
                    $0.updated = now
                }
                pending = 0
            }
            if closed {
                player.pause()
                timer.invalidate()
            }
        }
    }
}

final class Downloads: NSObject, URLSessionDownloadDelegate, AVAssetDownloadDelegate {
    static let shared = Downloads()
    private var observers: [String: NSKeyValueObservation] = [:]
    private let id = Bundle.main.bundleIdentifier ?? "reelbox"
    private lazy var files = URLSession(configuration: .background(withIdentifier: id + ".files"), delegate: self, delegateQueue: .main)
    private lazy var hls = AVAssetDownloadURLSession(configuration: .background(withIdentifier: id + ".hls"), assetDownloadDelegate: self, delegateQueue: .main)

    func restore() {
        for session in [files, hls] as [URLSession] {
            session.getAllTasks { tasks in
                DispatchQueue.main.async { tasks.forEach { self.watch($0) } }
            }
        }
    }

    func start(_ item: Item, _ stream: Stream) {
        Store.shared.update(item) { $0.updated = Date() }
        let task: URLSessionTask
        if stream.hls {
            let config = AVAssetDownloadConfiguration(asset: stream.asset, title: item.label)
            task = hls.makeAssetDownloadTask(downloadConfiguration: config)
        } else {
            var request = URLRequest(url: stream.url)
            for (field, value) in stream.headers { request.setValue(value, forHTTPHeaderField: field) }
            stream.cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
            task = files.downloadTask(with: request)
        }
        task.taskDescription = item.key
        watch(task)
        task.resume()
    }

    private func watch(_ task: URLSessionTask) {
        guard let key = task.taskDescription, task.state != .completed else { return }
        Store.shared.progress[key] = task.progress.fractionCompleted
        observers[key] = task.progress.observe(\.fractionCompleted) { progress, _ in
            DispatchQueue.main.async {
                if Store.shared.progress[key] != nil { Store.shared.progress[key] = progress.fractionCompleted }
            }
        }
    }

    func remove(_ item: Item) {
        for session in [files, hls] as [URLSession] {
            session.getAllTasks { $0.filter { $0.taskDescription == item.key }.forEach { $0.cancel() } }
        }
        if let file = Store.shared.records[item.key]?.file {
            try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/" + file)
        }
        Store.shared.progress[item.key] = nil
        Store.shared.update(item) { $0.file = nil; $0.downloaded = false }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let key = downloadTask.taskDescription, let item = Store.shared.records[key]?.item,
              let http = downloadTask.response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
        let ext = downloadTask.originalRequest?.url?.pathExtension.lowercased() ?? ""
        let name = key + "." + (["mp4", "m4v", "mov"].contains(ext) ? ext : "mp4")
        let target = URL.documentsDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        if (try? FileManager.default.moveItem(at: location, to: target)) != nil {
            Store.shared.update(item) { $0.file = "Documents/" + name }
        }
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let key = assetDownloadTask.taskDescription, let item = Store.shared.records[key]?.item,
              let range = location.path.range(of: "/Library/") else { return }
        Store.shared.update(item) { $0.file = "Library/" + location.path[range.upperBound...] }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let key = task.taskDescription, let item = Store.shared.records[key]?.item else { return }
        Store.shared.progress[key] = nil
        observers[key] = nil
        if error == nil, Store.shared.records[key]?.file != nil {
            Store.shared.update(item) { $0.downloaded = true }
        } else if (error as? URLError)?.code != .cancelled {
            Store.shared.message = "Download failed: \(item.label)"
        }
    }
}
