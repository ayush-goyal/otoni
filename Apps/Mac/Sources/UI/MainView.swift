import AppKit
import SwiftUI
import OtoniCore

// MARK: - Main window (sidebar + grouped settings, like System Settings / Raycast)

enum Pane: String, CaseIterable, Identifiable {
    case home, settings, account
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .settings: "Settings"
        case .account: "Account"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house"
        case .settings: "gearshape"
        case .account: "person.crop.circle"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var host: HostController
    @AppStorage("mainPane") private var paneRaw = Pane.home.rawValue

    private var pane: Binding<Pane?> {
        Binding(get: { Pane(rawValue: paneRaw) ?? .home }, set: { paneRaw = ($0 ?? .home).rawValue })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: pane) {
                ForEach(Pane.allCases) { p in SidebarLabel(pane: p).tag(p) }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .safeAreaInset(edge: .bottom) { SidebarFooter().environmentObject(host) }
        } detail: {
            Group {
                switch Pane(rawValue: paneRaw) ?? .home {
                case .home: HomePane()
                case .settings: SettingsPane(relay: host.relay)
                case .account: AccountPane()
                }
            }
            .environmentObject(host)
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.cream)
            .navigationTitle((Pane(rawValue: paneRaw) ?? .home).title)
            .animation(Theme.fade, value: paneRaw)
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 500, idealHeight: 560)
        .preferredColorScheme(.light)
        .tint(Theme.sageDeep)
    }
}

private struct SidebarLabel: View {
    var pane: Pane
    var body: some View {
        Label { Text(pane.title) } icon: { Image(systemName: pane.symbol).foregroundStyle(Theme.sageDeep) }
    }
}

/// Connection status at the bottom of the sidebar.
private struct SidebarFooter: View {
    @EnvironmentObject var host: HostController

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(color: host.connectedDevice != nil ? Theme.sage : Theme.secondaryText.opacity(0.5),
                      text: host.connectedDevice.map { "\($0) connected" } ?? "Waiting for iPhone")
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - Home: status, pairing, devices

private struct HomePane: View {
    @State private var browserOrigin = ""
    @State private var showBrowser = false

    private func browserURL(_ invite: PairingInvite) -> String? {
        guard let url = URL(string: browserOrigin.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", let name = url.host, name.hasSuffix(".ts.net"),
              url.user == nil, url.password == nil, url.port == 8443,
              var components = URLComponents(url: invite.url, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = components.queryItems?.filter { ["v", "id", "k", "i", "t"].contains($0.name) }
        guard let query = components.percentEncodedQuery else { return nil }
        return "https://\(name):8443/#\(query)"
    }

    @EnvironmentObject var host: HostController

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    ArtImage(name: Art.hero, symbol: "iphone", tint: Theme.sage)
                        .frame(width: 84, height: 84)
                        .mask(EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.6),
                                                         .init(color: .clear, location: 0.98)],
                                                 center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink)
                        Text(subline).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    if host.connectedDevice != nil {
                        Button("Disconnect") { host.disconnectAll() }
                    }
                }
                .padding(.vertical, 6)
            }

            if !host.permissions.screenRecording || !host.permissions.accessibility {
                Section("Needs your OK") {
                    PermissionRow(title: "Screen Recording", detail: "Show this Mac on your iPhone", granted: host.permissions.screenRecording,
                                  action: host.requestScreenRecording)
                    PermissionRow(title: "Accessibility", detail: "Let C3 press Skydive's buttons", granted: host.permissions.accessibility,
                                  action: host.requestAccessibility)
                }
            }

            Section("Right now") {
                LabeledContent("Skydive") { Text(skydiveText).foregroundStyle(Theme.secondaryText) }
                LabeledContent("Voice") { Text(host.voiceStatus.active ? "Live into Skydive" : "Idle").foregroundStyle(Theme.secondaryText) }
                if let last = host.skydiveState.lines.last {
                    LabeledContent("Last reply") { Text(last).foregroundStyle(Theme.secondaryText).lineLimit(2).multilineTextAlignment(.trailing) }
                }
            }

            Section("Pair an iPhone") {
                HStack(alignment: .center, spacing: 20) {
                    PhoneArt(qr: host.invite.flatMap { QRCode.image(for: $0.url.absoluteString, size: 360)?.cgImage(forProposedRect: nil, context: nil, hints: nil) },
                             paired: false)
                        .scaleEffect(0.62)
                        .frame(width: 150, height: 150)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with C3 on your iPhone").font(.system(size: 14, weight: .semibold))
                        if CloudDirectory.isEnabled {
                            Text("iPhones on your iCloud account connect automatically.").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                        }
                        Button("New Code") { host.createInvite() }.padding(.top, 2)
                    }
                    Spacer()
                }
            }

            Section("Safari · no iPhone app required") {
                DisclosureGroup("Pair a browser", isExpanded: $showBrowser) {
                    Text("Run tools/browser-mac.sh on this Mac with Tailscale connected on both devices.")
                    Button("Load browser code") {
                        let file = URL.applicationSupportDirectory.appending(path: "C3/browser-origin")
                        browserOrigin = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                        host.createInvite()
                    }
                    if let invite = host.invite, let link = browserURL(invite),
                       let qr = QRCode.image(for: link, size: 480) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 230, height: 230)
                        Text("Scan in Camera, then approve C3 Browser on this Mac.")
                    } else {
                        Text("Waiting for the browser helper and pairing code.").foregroundStyle(.secondary)
                    }
                }
            }

            if !host.pairedDevices.isEmpty || !host.cloudDevices.isEmpty {
                Section("Devices") {
                    ForEach(host.pairedDevices) { d in
                        DeviceRow(name: d.name, connected: host.connectedDeviceId == d.id) { host.unpair(d.id) }
                    }
                    ForEach(host.cloudDevices, id: \.deviceId) { d in
                        DeviceRow(name: d.name, connected: host.connectedDeviceId == d.deviceId) { host.unpair(d.deviceId) }
                    }
                }
            }
        }
        .onAppear { if host.invite == nil { host.createInvite() } }
    }

    private var headline: String {
        if let d = host.connectedDevice { return "\(d) is connected" }
        return "Waiting for your iPhone"
    }

    private var subline: String {
        if host.connectedDevice != nil { return host.voiceStatus.active ? "Your voice is going to Skydive." : "Ready when you are." }
        return "Open C3 on your iPhone."
    }

    private var skydiveText: String {
        let s = host.skydiveState
        if !s.installed { return "Not installed" }
        if !s.running { return "Not running" }
        return s.displayStatus
    }
}

private struct PermissionRow: View {
    var title: String
    var detail: String
    var granted: Bool
    var action: () -> Void

    var body: some View {
        LabeledContent {
            if granted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.sage)
            } else {
                Button("Allow…", action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

private struct DeviceRow: View {
    var name: String
    var connected: Bool
    var remove: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                if connected { Text("Connected").font(.system(size: 12)).foregroundStyle(Theme.sageDeep) }
                Button("Remove", role: .destructive, action: remove)
            }
        } label: {
            Label { Text(name) } icon: { Image(systemName: "iphone").foregroundStyle(Theme.sageDeep) }
        }
    }
}

// MARK: - Settings: one page

private struct SettingsPane: View {
    @EnvironmentObject var host: HostController
    @ObservedObject var relay: RelayClient
    @Environment(\.openWindow) private var openWindow
    @AppStorage("voicePauseAfter") private var pauseAfter: Double = 0
    @AppStorage("endSkydiveOnDisconnect") private var endOnDisconnect = true
    @State private var relayDraft = ""
    @State private var relayInvalid = false

    var body: some View {
        Form {
            Section("Voice") {
                Picker("Stop when nobody's talking", selection: $pauseAfter) {
                    Text("Never").tag(0.0)
                    Text("After 1 minute").tag(60.0)
                    Text("After 3 minutes").tag(180.0)
                    Text("After 10 minutes").tag(600.0)
                }
                Toggle("Stop Skydive when iPhone disconnects", isOn: $endOnDisconnect)
                if !host.voiceReady {
                    LabeledContent("C3 Microphone") { Button("Set Up") { host.setUpVoice() } }
                }
            }
            Section("Skydive") {
                LabeledContent("Shortcut") { ShortcutRecorder(shortcut: $host.skydiveShortcut) }
            }
            Section("General") {
                Toggle("Open C3 at login", isOn: $host.launchAtLogin)
                Toggle("Keep this Mac awake", isOn: $host.keepAwake)
                LabeledContent("Setup") {
                    Button("Run Setup Again") {
                        UserDefaults.standard.set(false, forKey: "onboardingComplete")
                        openWindow(id: "onboarding")
                        NSApp.activate()
                    }
                }
            }
            Section("About C3") {
                Text("C3 by Marcus Gibson")
                Link("Based on Otoni by Ayush Goyal and the Otoni contributors", destination: URL(string: "https://github.com/ayush-goyal/otoni")!)
                Link("MIT License", destination: URL(string: "https://github.com/creedants/c3/blob/main/LICENSE")!)
            }
            Section("Network") {
                LabeledContent("Anywhere (relay)") { Text(relayStatus).foregroundStyle(Theme.secondaryText) }
                TextField("Relay URL", text: $relayDraft, prompt: Text("https://…workers.dev"))
                    .onSubmit { relayInvalid = !relay.setBaseURL(relayDraft, restartIfRunning: host.servicesRunning) }
                    .onAppear { relayDraft = relay.baseURL }
                if relayInvalid {
                    Text("That isn't a web address. Use https://…").font(.system(size: 11)).foregroundStyle(.red)
                }
            }
        }
    }

    private var relayStatus: String {
        switch relay.status {
        case .online: "Online"
        case .connecting: "Connecting…"
        case .failed(let m): m
        case .off: relay.isConfigured ? "Off" : "Not set up"
        }
    }
}

// MARK: - Account

private struct AccountPane: View {
    @ObservedObject private var account = AccountStore.shared

    var body: some View {
        Form {
            if !AccountStore.isRequired {
                Section {
                    LabeledContent("Account") { Text("Not required in this build").foregroundStyle(Theme.secondaryText) }
                }
            } else { Section {
                LabeledContent("Signed in as") { Text(account.email ?? "—").foregroundStyle(Theme.secondaryText).textSelection(.enabled) }
                LabeledContent("Access") { Text(account.isApproved ? "Approved" : "On the waitlist").foregroundStyle(Theme.secondaryText) }
                LabeledContent("") { Button("Sign Out") { Task { await account.signOut() } }.disabled(account.busy) }
            } }
            Section {
                LabeledContent("Version") {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–").foregroundStyle(Theme.secondaryText)
                }
                HStack(spacing: 16) {
                    if let origin = AccountStore.origin {
                        Link("Privacy", destination: origin.appendingPathComponent("privacy-policy"))
                        Link("Terms", destination: origin.appendingPathComponent("terms-and-conditions"))
                        Link("Support", destination: origin.appendingPathComponent("support"))
                    }
                }
                .font(.system(size: 12))
                .tint(Theme.sageDeep)
            }
        }
    }
}

// MARK: - Menu bar (standard macOS menu)

struct MenuBarMenu: View {
    @EnvironmentObject var host: HostController
    @Environment(\.openWindow) private var openWindow

    @ObservedObject private var account = AccountStore.shared

    var body: some View {
        if !account.isApproved {
            Text(account.email == nil ? "Not signed in" : "On the waitlist")
            Button(account.email == nil ? "Sign In…" : "Check Again…") {
                openWindow(id: "onboarding")
                NSApp.activate()
            }
            Divider()
            Button("Quit C3") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } else {
            approvedMenu
        }
    }

    @ViewBuilder private var approvedMenu: some View {
        Text(statusLine)
        if host.skydiveState.running {
            Text("Skydive: \(host.skydiveState.displayStatus)")
        }
        Divider()
        Button("Open C3") { open(.home) }
        Button("Pair iPhone…") { open(.home) }
        if host.connectedDevice != nil {
            Button("Disconnect iPhone") { host.disconnectAll() }
        }
        Divider()
        Button("Settings…") { open(.settings) }
            .keyboardShortcut(",")
        Button("Quit C3") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        if let d = host.connectedDevice { return host.voiceStatus.active ? "\(d) · voice live" : "\(d) connected" }
        return "Waiting for iPhone"
    }

    private func open(_ pane: Pane) {
        UserDefaults.standard.set(pane.rawValue, forKey: "mainPane")
        openWindow(id: "main")
        NSApp.activate()
    }
}

extension SkydiveState {
    /// Skydive's own turn label when it shows one, otherwise what its buttons imply.
    var displayStatus: String {
        if let status, !status.isEmpty { return status }
        if isWorking { return "Working" }
        if isListening { return "Listening" }
        return "Ready"
    }
}
