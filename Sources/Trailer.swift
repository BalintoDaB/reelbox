import SwiftUI
import WebKit
import CoreMotion

/// How far the phone has been tilted from the way it is usually held, from -1 to 1.
@Observable final class Motion {
    private(set) var x = 0.0
    private(set) var y = 0.0
    private let manager = CMMotionManager()
    private var base: (x: Double, y: Double)?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let gravity = data?.gravity else { return }
            var rest = base ?? (x: gravity.x, y: gravity.y)
            // Drift towards the current angle so the poster re-centres in any posture.
            rest.x += (gravity.x - rest.x) * 0.01
            rest.y += (gravity.y - rest.y) * 0.01
            base = rest
            x = max(-1, min(1, (gravity.x - rest.x) * 3))
            y = max(-1, min(1, (gravity.y - rest.y) * 3))
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        base = nil
        x = 0
        y = 0
    }
}

private struct TrailerVideo: Decodable {
    let key: String
    let site: String
    let type: String
}

private struct TrailerList: Decodable { let results: [TrailerVideo] }

/// The detail screen poster: follows the phone's tilt and plays the trailer when tapped.
struct TiltPoster: View {
    let media: Media
    @State private var motion = Motion()
    @State private var trailer: String?
    @State private var playing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { playing = true } label: {
            Poster(media: media)
                .frame(height: 330)
                .overlay {
                    if trailer != nil {
                        Image(systemName: "play.fill").font(.title)
                            .padding(20).glassEffect(.regular, in: .circle)
                    }
                }
        }
        .buttonStyle(Press())
        .disabled(trailer == nil)
        .accessibilityLabel("Play trailer")
        .rotation3DEffect(.degrees(motion.x * 12), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(motion.y * 12), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .shadow(color: amber.opacity(0.35), radius: 30, x: -motion.x * 14, y: 12 + motion.y * 10)
        .onAppear { if !reduceMotion { motion.start() } }
        .onDisappear { motion.stop() }
        .task {
            guard let list: TrailerList = try? await TMDB.get("\(media.kind)/\(media.id)/videos") else { return }
            let videos = list.results.filter { $0.site == "YouTube" }
            trailer = (videos.first { $0.type == "Trailer" } ?? videos.first { $0.type == "Teaser" })?.key
        }
        .sheet(isPresented: $playing) {
            if let trailer {
                TrailerWeb(key: trailer)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .presentationDetents([.medium])
                    .presentationBackground(.black)
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

private struct TrailerWeb: UIViewRepresentable {
    let key: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        let html = """
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <body style="margin:0;background:#000">
        <iframe style="border:0;width:100vw;height:100vh" src="https://www.youtube.com/embed/\(key)?autoplay=1&playsinline=1"
        referrerpolicy="strict-origin-when-cross-origin" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>
        """
        // YouTube refuses embeds that send no referrer, so the page gets the app's own origin.
        view.loadHTMLString(html, baseURL: URL(string: "https://com.balintodab.reelbox"))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
