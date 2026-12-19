import AppKit
import ApplicationServices
import CoreImage.CIFilterBuiltins
import Foundation
import IOKit.pwr_mgt
import SystemConfiguration
import ScreenCaptureKit
import OtoniCore

// MARK: - Permissions

enum Permissions {
    private static let screenCheck = ScreenAccessCheck()
    static var screenRecording: Bool { screenCheck.allowed(preflight: CGPreflightScreenCaptureAccess()) }

    static func captureFailed() { screenCheck.recordCapture(success: false) }

    // Only called by the local Test screen button. Never retain or forward the image.
    static func testScreen() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw NSError(domain: "C3.NoDisplay", code: 1) }
        let config = SCStreamConfiguration()
        config.width = 64
        config.height = 40
        config.capturesAudio = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        _ = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        screenCheck.recordCapture(success: true)
    }

    static var accessibility: Bool { AXIsProcessTrusted() }

    // Ask once per launch, and only on a user click. Subsequent clicks show Settings.
    @MainActor private static var askedForScreen = false

    @MainActor static func requestScreenRecording() {
        guard !screenRecording else { return }
        if !askedForScreen {
            askedForScreen = true
            if CGRequestScreenCaptureAccess() { return }
        }
        if !screenRecording {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }

    @MainActor private static var askedForControl = false

    @MainActor static func requestAccessibility() {
        guard !accessibility else { return }
        if !askedForControl {
            askedForControl = true
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return  // The system presents its own asynchronous prompt.
        }
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        DragHelperPanel.shared.show()
    }

    static var current: HostPermissions { .init(screenRecording: screenRecording, accessibility: accessibility) }

    private static func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Keep awake

/// Holds an IOKit power assertion. The Mac must stay awake to be reachable remotely.
final class PowerAssertion {
    private var id: IOPMAssertionID = 0
    private(set) var isHeld = false

    func hold(_ type: String, reason: String) {
        guard !isHeld else { return }
        isHeld = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id) == kIOReturnSuccess
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(id)
        isHeld = false
    }

    deinit { release() }
}

// MARK: - Network addresses

enum NetworkAddresses {
    struct Address {
        enum Kind { case lan, tailscale, other }
        var interface: String
        var ip: String
        var kind: Kind
    }

    static func ipv4() -> [Address] {
        var result: [Address] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            let name = String(cString: ifa.ifa_name)
            let kind: Address.Kind = isCGNAT(ip) ? .tailscale : (name.hasPrefix("en") ? .lan : .other)
            result.append(.init(interface: name, ip: ip, kind: kind))
        }
        return result
    }

    /// Tailscale assigns addresses from 100.64.0.0/10.
    static func isCGNAT(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        return p.count == 4 && p[0] == 100 && (64...127).contains(p[1])
    }

    /// MagicDNS name (e.g. "my-mac.tail1234.ts.net") from the installed Tailscale app, if any.
    static func tailscaleDNSName() async -> String? {
        let candidates = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["status", "--json", "--peers=false"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            p.terminationHandler = { _ in
                let data = out.fileHandleForReading.readDataToEndOfFile()
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let me = json["Self"] as? [String: Any],
                      let dns = me["DNSName"] as? String, !dns.isEmpty
                else { return cont.resume(returning: nil) }
                cont.resume(returning: dns.hasSuffix(".") ? String(dns.dropLast()) : dns)
            }
            do { try p.run() } catch { cont.resume(returning: nil) }
        }
    }

    /// Addresses to embed in a pairing invite, most-preferred first.
    static func pairingAddresses() async -> [String] {
        let all = Perf.measure("ipv4()") { ipv4() }
        var list = all.filter { $0.kind == .lan }.map(\.ip)
        if let dns = await tailscaleDNSName() { list.append(dns) }
        list += all.filter { $0.kind == .tailscale }.map(\.ip)
        if let local = Perf.measure("localHostName") { localHostName() } { list.append(local) }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    static func localHostName() -> String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String? else { return nil }
        return "\(name).local"
    }
}

// MARK: - QR

enum QRCode {
    private static let context = CIContext()

    static func image(for string: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // Keep one pixel per module. SwiftUI draws it at an integer multiple without smoothing.
        return context.createCGImage(output, from: output.extent)
    }
}
