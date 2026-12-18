import AppKit
import ImageIO
import SwiftUI
import OtoniCore

// MARK: - Loading

/// Pre-rendered 3D art bundled from Apps/Shared/Art. Decoded once (downsampled) and cached.
/// Anything missing falls back to a symbol placeholder, so the UI never depends on the files existing.
enum Art {
    static let hero = "brand-mark"
    static let orb = "art-orb"
    static let orbLive = "art-orb-live"
    static let screen = "art-screen"
    static let cursor = "art-cursor"
    static let mic = "art-mic"
    static let check = "art-check"
    static let phone = "art-phone"
    static let appIcon = "art-appicon"

    /// Longest edge to decode at. Plenty for 2× displays at the sizes the UI uses.
    private static let maxPixels: [String: Int] = [hero: 1400, phone: 1100]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CGImage] = [:]
    nonisolated(unsafe) private static var missing: Set<String> = []

    static func cgImage(_ name: String) -> CGImage? {
        let hit: (CGImage?, Bool) = lock.withLock { (cache[name], missing.contains(name)) }
        if let image = hit.0 { return image }
        if hit.1 { return nil }
        let image = decode(name)
        lock.withLock {
            if let image { cache[name] = image } else { missing.insert(name) }
        }
        return image
    }

    /// Decode everything off the main thread at launch so the first window never waits on PNG decoding.
    static func prewarm() {
        DispatchQueue.global(qos: .userInitiated).async {
            for name in [hero, orb, orbLive, screen, cursor, mic, check, phone] { _ = cgImage(name) }
            _ = phoneScreen
        }
    }

    private static func decode(_ name: String) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels[name] ?? 512,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The phone render's screen, normalized with a top-left origin (from art-phone.json).
    static let phoneScreen: CGRect = {
        struct R: Decodable { var x, y, w, h: CGFloat }
        guard let url = Bundle.main.url(forResource: phone, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let r = try? JSONDecoder().decode(R.self, from: data) else {
            return CGRect(x: 0.075, y: 0.03, width: 0.85, height: 0.94)
        }
        return CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
    }()
}

// MARK: - Static art

/// A still piece of art, or a glassy symbol placeholder when the file isn't there.
struct ArtImage: View {
    var name: String
    var symbol: String
    var tint: Color = Theme.accent

    var body: some View {
        if let image = Art.cgImage(name) {
            Image(decorative: image, scale: 2)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            ArtPlaceholder(symbol: symbol, tint: tint)
        }
    }
}

struct ArtPlaceholder: View {
    var symbol: String
    var tint: Color

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height, 180)
            ZStack {
                Circle().fill(tint.opacity(0.18))
                Image(systemName: symbol)
                    .font(.system(size: side * 0.36, weight: .medium))
                    .foregroundStyle(tint)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Pairing

/// Both entry points show exactly one code. Never substitute an app URL for a Safari link.
struct PairingCodeView: View {
    @EnvironmentObject private var host: HostController
    @State private var browser = false
    @State private var origin: String?
    @State private var loaded = false
    @State private var copied = false
    @State private var qr: CGImage?
    @State private var grant: BrowserGrant?
    @State private var grantError = false

    private struct BrowserGrant: Encodable {
        let id = UUID().uuidString
        let code = String(format: "%08d", Int.random(in: 0..<100_000_000))
        let expires = Int64(Date().addingTimeInterval(120).timeIntervalSince1970 * 1000)
        let origin: String
        let fragment: String
    }

    private var grantFile: URL { URL.applicationSupportDirectory.appending(path: "C3/browser-pair.json") }

    private func revoke() {
        if let grant, let contents = try? Data(contentsOf: grantFile),
           let record = try? JSONSerialization.jsonObject(with: contents) as? [String: Any] {
            if record["id"] as? String == grant.id { try? FileManager.default.removeItem(at: grantFile) }
        }
        grant = nil
    }

    private func updateCode(_ url: URL?) {
        revoke()
        grantError = false
        copied = false
        qr = nil
        guard let url else { return }
        guard browser, let fragment = url.fragment, let name = url.host else {
            qr = QRCode.image(for: url.absoluteString)
            return
        }
        // Camera only needs to recognize a conventional, short HTTPS address.
        let site = "https://\(name):8443"
        let next = BrowserGrant(origin: site, fragment: fragment)
        do {
            try PrivateFile.write(JSONEncoder().encode(next), to: grantFile.path)
            grant = next
            qr = QRCode.image(for: site + "/")
        } catch { grantError = true }
    }

    private var link: URL? {
        guard loaded, let invite = host.invite else { return nil }
        return browser ? origin.flatMap { invite.browserURL(origin: $0) } : invite.url
    }

    var body: some View {
        VStack(spacing: 8) {
            Picker("Open in", selection: $browser) {
                Text("Safari").tag(true)
                Text("C3 iPhone app").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 268)
            if loaded && browser && (origin == nil || (host.invite != nil && link == nil)) {
                Text("Start tools/browser-mac.sh on this Mac with Tailscale connected on both devices.")
                    .multilineTextAlignment(.center).frame(width: 300)
            } else if let link {
                if browser {
                    if let grant {
                        Text("Open in iPhone Safari").font(.callout)
                        Text(grant.origin).font(.system(.body, design: .monospaced))
                            .textSelection(.enabled).multilineTextAlignment(.center)
                        Text(grant.code).font(.system(size: 32, weight: .semibold, design: .monospaced))
                            .tracking(3)
                        Text("Enter these digits within 2 minutes.").font(.callout)
                    } else {
                        Text(grantError ? "Couldn’t create a number. Use Copy Safari link." : "Code used or expired. Choose New code to try again.")
                            .font(.callout)
                    }
                }
                if let qr {
                    let side = CGFloat(qr.width * max(1, (browser ? 128 : 224) / qr.width))
                    Image(decorative: qr, scale: 1).interpolation(.none).resizable()
                        .frame(width: side, height: side)
                        .padding(max(16, 4 * side / CGFloat(qr.width)))
                        .background(Color.white)
                }
                if !browser {
                    Text("Scan inside the installed C3 app. For Camera, choose Safari.")
                        .font(.callout).multilineTextAlignment(.center)
                }
                HStack {
                    Button("New code") { host.createInvite() }
                    if browser {
                        Button(copied ? "Link copied" : "Copy Safari link") {
                            let board = NSPasteboard.general
                            board.clearContents()
                            copied = board.setString(link.absoluteString, forType: .string)
                            let change = board.changeCount
                            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                                if board.changeCount == change { board.clearContents() }
                                copied = false
                            }
                        }
                        .help("Private pairing link. Paste into Safari on your own phone.")
                    }
                }
            } else if loaded && host.invite == nil {
                Button("New pairing code") { host.createInvite() }
            } else { ProgressView() }
        }
        .onChange(of: link, initial: true) { _, value in updateCode(value) }
        .onDisappear { revoke() }
        .task {
            let file = URL.applicationSupportDirectory.appending(path: "C3/browser-origin")
            while !Task.isCancelled {
                let next = try? String(contentsOf: file, encoding: .utf8)
                if next != origin {
                    origin = next
                    if next != nil { browser = true }
                }
                if let grant, Date().timeIntervalSince1970 * 1000 >= Double(grant.expires)
                    || !FileManager.default.fileExists(atPath: grantFile.path) {
                    revoke()
                    qr = nil
                }
                loaded = true
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
