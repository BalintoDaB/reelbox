import SwiftUI

struct TVDevice: Decodable, Identifiable {
    let id: String
    let device_name: String
    let revoked_at: String?
}

/// Approves the code shown on an Android TV and lists connected TVs.
struct TVPairView: View {
    @State var code = ""
    @State private var message: String?
    @State private var devices: [TVDevice] = []
    @State private var busy = false

    var body: some View {
        let account = Account.shared
        Form {
            if account.session == nil {
                Section {
                    NavigationLink("Sign in or create account") { SignInView() }
                } footer: {
                    Text("Sign in first, then connect the TV.")
                }
            } else {
                Section {
                    TextField("6-digit code", text: $code).keyboardType(.numberPad).font(.title2.monospacedDigit())
                    Button("Connect this TV") { Task { await approve() } }
                        .disabled(code.count < 6 || busy)
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Only connect a code you can see on your own TV. It gets your sources, My List and progress.")
                }
                Section("Connected TVs") {
                    ForEach(devices.filter { $0.revoked_at == nil }) { device in
                        HStack {
                            Text(device.device_name)
                            Spacer()
                            Button("Remove", role: .destructive) { Task { await remove(device) } }
                        }
                    }
                }
            }
        }
        .navigationTitle("Connect a TV")
        .task(id: account.session?.user) { await load() }
    }

    private func approve() async {
        busy = true
        defer { busy = false }
        do {
            // Upload first, so the TV finds everything on its first sync.
            await Account.shared.sync()
            _ = try await Account.shared.tv(["action": "approve", "code": code])
            message = "Connected. Your TV will update in a few seconds."
            try? await Task.sleep(for: .seconds(4))
            await load()
        } catch {
            message = error.localizedDescription
        }
    }

    private func remove(_ device: TVDevice) async {
        _ = try? await Account.shared.tv(["action": "revoke", "device_id": device.id])
        await load()
    }

    private func load() async {
        struct List: Decodable { let devices: [TVDevice] }
        guard Account.shared.session != nil, let data = try? await Account.shared.tv(["action": "devices"]),
              let list = try? JSONDecoder().decode(List.self, from: data) else { return }
        devices = list.devices
    }
}

private struct PairCode: Identifiable { let id: String }

/// Opens the pairing screen when the TV's QR code is scanned with the camera.
struct TVLink: ViewModifier {
    @State private var pair: PairCode?
    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard url.scheme == "reelbox", url.host() == "tv-pair",
                      let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "code" })?.value else { return }
                pair = PairCode(id: code)
            }
            .sheet(item: $pair) { pair in
                NavigationStack { TVPairView(code: pair.id) }
            }
    }
}
