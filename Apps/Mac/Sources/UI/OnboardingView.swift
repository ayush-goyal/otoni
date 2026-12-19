import SwiftUI
import OtoniCore

enum OnboardingStep: Int, CaseIterable {
    case welcome, access, connect
}

/// Three calm steps. Layout never moves: art up top, title and one line below, back / dots / Continue at the bottom.
/// Only the content crossfades between steps.
struct OnboardingView: View {
    @EnvironmentObject var host: HostController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var step: OnboardingStep
    static let size = CGSize(width: 620, height: 640)
    static let stageHeight: CGFloat = 380

    init(initialStep: Int = 0) {
        _step = State(initialValue: OnboardingStep(rawValue: min(max(initialStep, 0), OnboardingStep.allCases.count - 1)) ?? .welcome)
    }

    var body: some View {
        FullBleedWindowContent(size: Self.size) {
            ZStack(alignment: .top) {
                Theme.cream
                // A soft warm light behind the art. Static.
                RadialGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0)], center: .init(x: 0.5, y: 0.34),
                               startRadius: 0, endRadius: 320)
                VStack(spacing: 0) {
                    stage
                        .frame(width: Self.size.width, height: Self.stageHeight)
                    caption.padding(.top, 14)
                    Spacer(minLength: 0)
                }
                footer.frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .c3Window()
        .onAppear {
            NSApp.activate()
            host.refreshPermissions()
            // Skydive's default. The ✦ button on the phone presses whatever this is.
            if host.skydiveShortcut.isEmpty { host.skydiveShortcut = ShortcutDisplay.fallback }
            if step == .connect { host.createInvite() }
        }
        .onChange(of: host.permissions.accessibility) { _, granted in
            if granted { DragHelperPanel.shared.dismiss() }
        }
        .onDisappear {
            DragHelperPanel.shared.dismiss()
            host.cancelInvite()
        }
    }

    // MARK: Stage (art on a soft sky)

    private var stage: some View {
        ZStack {
            switch step {
            case .welcome:
                ArtImage(name: Art.hero, symbol: "iphone.radiowaves.left.and.right", tint: Theme.sage)
                    .frame(width: 216, height: 216)
                    .padding(.top, 34)
                    .transition(.opacity)
            case .access:
                VStack(spacing: 18) {
                    AccessTiles(host: host)
                    PermissionRecovery(host: host)
                }
                .padding(.top, 24)
                .transition(.opacity)
            case .connect:
                if isConnected {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 88)).foregroundStyle(Theme.sageDeep)
                } else {
                    PairingCodeView()
                }
            }
        }
    }

    private var isConnected: Bool { host.connectedDevice != nil && host.invite == nil }

    // MARK: Caption

    private var caption: some View {
        VStack(spacing: Space.s) {
            Text(title)
                .font(Fonts.title)
                .foregroundStyle(Theme.ink)
            subtitle
                .frame(height: 26)
        }
        .multilineTextAlignment(.center)
        .frame(width: Self.size.width)
        .id(step)
        .transition(.opacity)
    }

    private var title: String {
        switch step {
        case .welcome: "C3"
        case .access: host.permissions.screenRecording ? "Ready to pair" : "Allow screen access"
        case .connect: isConnected ? "Connected" : "Pair your iPhone"
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        switch step {
        case .welcome:
            Text("Talk to your Mac from anywhere.").font(Fonts.subtitle).foregroundStyle(Theme.secondaryText)
        case .access:
            Text("Screen lets you view. Control enables clicks and typing. Voice is optional.").font(Fonts.subtitle).foregroundStyle(Theme.secondaryText)
        case .connect:
            if let device = host.connectedDevice, isConnected {
                Text(device).font(Fonts.subtitle).foregroundStyle(Theme.secondaryText)
            } else if CloudDirectory.isEnabled && CloudDirectory.isSignedIn {
                GlassChip(icon: "checkmark", text: "iCloud")
                    .help("iPhones on your Apple ID connect automatically.")
            } else {
                Text("Approve the connection on this Mac.").font(Fonts.subtitle).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        ZStack {
            PageDots(count: OnboardingStep.allCases.count, index: step.rawValue)
            HStack {
                // Always laid out so nothing shifts; hidden on the first step.
                Button(action: back) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(CircleButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("Back (Esc)")
                .opacity(step == .welcome ? 0 : 1)
                .disabled(step == .welcome)

                Spacer()

                Button(primaryTitle, action: next)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canContinue)
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.bottom, Space.xl)
    }

    // MARK: Navigation

    private var canContinue: Bool {
        step != .access || host.permissions.screenRecording
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: "Get Started"
        case .access: "Continue"
        case .connect: "Done"
        }
    }

    private func next() {
        guard canContinue else { return }
        if step == .connect { finish() } else if let s = OnboardingStep(rawValue: step.rawValue + 1) { go(to: s) }
    }

    private func back() {
        if let s = OnboardingStep(rawValue: step.rawValue - 1) { go(to: s) }
    }

    private func go(to target: OnboardingStep) {
        if step == .access { DragHelperPanel.shared.dismiss() }
        if step == .connect { host.cancelInvite() }
        if target == .connect { host.createInvite() }
        withAnimation(Theme.fade) { step = target }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "onboardingComplete")
        DragHelperPanel.shared.dismiss()
        openWindow(id: "main")
        dismissWindow(id: "onboarding")
    }
}

// MARK: - Access tiles

struct PermissionRecovery: View {
    @ObservedObject var host: HostController
    @State private var showReport = false

    var body: some View {
        VStack(spacing: 6) {
            if !host.permissions.screenRecording || !host.permissions.accessibility {
                if !host.permissions.screenRecording {
                    Text("Test screen captures and discards one small frame. macOS may ask for access.")
                        .font(.caption).multilineTextAlignment(.center)
                    if host.screenTestResult != "Untested" && !host.testingScreen {
                        Text("Last screen test: \(host.screenTestResult)").font(.caption)
                    }
                }
                HStack {
                    if !host.permissions.screenRecording {
                        Button(host.testingScreen ? "Testing…" : "Test screen") {
                            Task { await host.testScreenAccess() }
                        }
                        .disabled(host.testingScreen)
                    }
                    Button("Check again") {
                        host.refreshPermissions()
                        showReport = true
                    }
                    .popover(isPresented: $showReport) {
                        Text(host.permissionReport).font(.body.monospaced()).textSelection(.enabled).padding()
                    }
                    Button("Show C3 in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
                .buttonStyle(.bordered)
            }
            if let message = host.voiceStatus.message, !host.voiceReady {
                Text(message).font(.caption).lineLimit(2).help(message)
            }
        }
    }
}

private struct AccessTiles: View {
    @ObservedObject var host: HostController

    var body: some View {
        HStack(alignment: .top, spacing: Space.l) {
            AccessTile(art: Art.screen, symbol: "rectangle.dashed.badge.record", tint: Theme.blue, label: "Screen",
                       state: host.permissions.screenRecording ? .done : .allow, action: host.requestScreenRecording)
            AccessTile(art: Art.cursor, symbol: "cursorarrow.click.2", tint: Theme.sage,
                       label: "Control", state: host.permissions.accessibility ? .done : .allow,
                       action: host.requestAccessibility)
            AccessTile(art: Art.mic, symbol: "waveform", tint: Theme.mint, label: "Voice",
                       state: host.voiceReady ? .done : (host.voiceCheck ? .waiting : .allow),
                       optional: true, action: host.setUpVoice)
        }
    }
}

private struct AccessTile: View {
    enum Status { case allow, waiting, done }

    var art: String
    var symbol: String
    var tint: Color
    var label: String
    var state: Status
    var optional = false
    var action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ArtImage(name: art, symbol: symbol, tint: tint)
                .frame(width: 92, height: 92)
                .padding(.top, 26)
            Text(label)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.ink)
                .padding(.top, 12)
            Spacer(minLength: 0)
            ZStack { control }
                .frame(height: 34)
                .padding(.bottom, 20)
                .animation(Theme.fade, value: state)
        }
        .frame(width: 168, height: 236)
        .surface(cornerRadius: 26)
    }

    @ViewBuilder
    private var control: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.sageDeep)
                .frame(width: 32, height: 32)
                .background(Theme.mint, in: .circle)
                .help("Allowed")
                .transition(.opacity)
        case .waiting:
            Text("Checking…").font(.callout)
        case .allow:
            Group {
                if optional {
                    Button("Set up voice", action: action)
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        .help("Optional: lets your iPhone's voice reach Skydive.")
                } else {
                    Button("Allow", action: action)
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                }
            }
            .transition(.opacity)
        }
    }
}

private struct PageDots: View {
    var count: Int
    var index: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(Theme.ink.opacity(i == index ? 0.6 : 0.14))
                    .frame(width: 6, height: 6)
            }
        }
        .animation(Theme.fade, value: index)
        .accessibilityLabel("Step \(index + 1) of \(count)")
    }
}
