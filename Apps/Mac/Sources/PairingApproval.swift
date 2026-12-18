import AppKit

/// Asks on the Mac before a new device that used a pairing code gets control. A valid code alone isn't enough:
/// another app on the phone could have received the `c3remote://` link. Deny is the default: Return, Escape,
/// or no answer within the timeout all refuse.
@MainActor
final class PairingApproval: NSObject {
    private let alert = NSAlert()
    private var completion: ((Bool) -> Void)?
    private var timer: Timer?

    init(deviceName: String, timeout: TimeInterval = 60, completion: @escaping (Bool) -> Void) {
        self.completion = completion
        super.init()
        // The name comes from the phone: keep it to one short line.
        let name = String(deviceName.components(separatedBy: .newlines).joined(separator: " ").prefix(40))
        alert.messageText = "“\(name)” wants to control this Mac. Allow?"
        alert.informativeText = "It will see your screen and can click and type. Allow only if you just entered or scanned the pairing code on this Mac."
        alert.alertStyle = .warning
        let allow = alert.addButton(withTitle: "Allow")
        let deny = alert.addButton(withTitle: "Deny")
        allow.keyEquivalent = ""
        deny.keyEquivalent = "\r"
        allow.target = self
        allow.action = #selector(allowClicked)
        deny.target = self
        deny.action = #selector(denyClicked)
        alert.layout()
        let window = alert.window
        window.level = .floating
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        timer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(false) }
        }
    }

    /// Closes the prompt without answering (the connection went away).
    func cancel() { finish(nil) }

    @objc private func allowClicked() { finish(true) }
    @objc private func denyClicked() { finish(false) }

    private func finish(_ allowed: Bool?) {
        guard let completion else { return }
        self.completion = nil
        timer?.invalidate()
        timer = nil
        alert.window.orderOut(nil)
        if let allowed { completion(allowed) }
    }
}
