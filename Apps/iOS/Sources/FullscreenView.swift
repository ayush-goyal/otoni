import SwiftUI
import OtoniCore

/// A single video surface with mutually exclusive direct and indirect input.
struct FullscreenView: View {
    @ObservedObject var connection: HostConnection
    @ObservedObject var audio: SessionAudio
    @Binding var pointer: RemotePointer
    @Binding var trackpad: Bool
    var exitOnPortrait = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("pointerSpeed") private var pointerSpeed = 1.0
    @State private var precision = false
    @State private var collapsed = false

    private var preview: Bool { connection.host.id == "preview" }
    private var working: Bool { connection.skydive?.isWorking == true }
    private var enabled: Bool {
        scenePhase == .active && !working && (preview || connection.phase == .streaming)
    }

    private var aspect: Double {
        if let size = connection.relayedVideoSize ?? connection.glanceImage?.size,
           size.width > 0, size.height > 0 { return Double(size.width / size.height) }
        if let display = connection.hostInfo?.displays.first(where: { display in
            connection.selectedDisplay.map { $0 == display.id } ?? display.isMain
        }), display.heightPoints > 0 {
            return Double(display.widthPoints) / Double(display.heightPoints)
        }
        return 1.6
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZStack {
                RemoteScreenView(track: connection.videoTrack, image: connection.glanceImage,
                                 sink: connection.media == .relayed ? connection.videoSink : nil,
                                 sinkSize: connection.relayedVideoSize, interactive: enabled && !trackpad,
                                 pointer: trackpad ? pointer : nil, send: directInput)
                if preview {
                    FakeDesktop().aspectRatio(1.6, contentMode: .fit).allowsHitTesting(false)
                }
                if trackpad && enabled { pad }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()

            VStack(spacing: 0) {
                toolbar
                Spacer(minLength: 0)
                if !collapsed || audio.expanded || working || audio.voiceError != nil {
                    let alongside = verticalSizeClass == .compact && !audio.expanded
                        && audio.voiceError == nil && !working && connection.voice?.available == true
                    let layout = alongside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 4))
                    layout {
                        ControlBar(connection: connection, audio: audio, preview: preview, compact: true)
                            .frame(maxWidth: alongside ? 178 : 560)
                        if !collapsed && !working {
                            FullscreenKeys(active: enabled && !connection.switchingDisplay &&
                                           connection.hostInfo?.permissions.accessibility != false) { event in
                                guard enabled, !preview, !connection.switchingDisplay else { return }
                                connection.send(event)
                            }
                            .padding(.horizontal, 6)
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onChange(of: trackpad) { _, _ in
            releaseDrag()
            Haptics.tap(.light)
        }
        .onChange(of: enabled) { _, active in if !active { releaseDrag() } }
        .onDisappear { releaseDrag() }
        .onChange(of: verticalSizeClass) { _, c in
            releaseDrag()
            if c == .regular, exitOnPortrait { dismiss() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            if exitOnPortrait, UIDevice.current.orientation == .portrait { dismiss() }
        }
        .onChange(of: connection.phase) { _, p in if p != .streaming && !preview { dismiss() } }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            if !collapsed {
                tool("xmark", "Exit full screen") { dismiss() }
                ViewThatFits(in: .horizontal) {
                    Text(connection.statusText)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(.regularMaterial, in: Capsule())
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
                Spacer(minLength: 0)
                Picker("Pointer mode", selection: $trackpad) {
                    Text("Tap to click").tag(false)
                    Text("Trackpad").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 230)
                .padding(4)
                .background(.regularMaterial, in: Capsule())
                if trackpad {
                    tool("scope", "Precision mode", active: precision) { precision.toggle() }
                        .accessibilityValue(precision ? "On" : "Off")
                }
            }
            Spacer(minLength: 0)
            tool(collapsed ? "slider.horizontal.3" : "chevron.up",
                 collapsed ? "Show controls" : "Hide controls") { collapsed.toggle() }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
    }

    private func tool(_ icon: String, _ label: String, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? Color.white : Palette.sageDeep)
                .frame(width: 44, height: 44)
                .background(active ? Palette.sageDeep : Color.white.opacity(0.9), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private var pad: some View {
        TrackpadSurface(move: { delta, width in
            guard enabled, trackpad else { return }
            let speed = precision ? 0.25 : pointerSpeed
            let movement = pointer.move(dx: Double(delta.x) * speed, dy: Double(delta.y) * speed,
                                        width: Double(min(width, 400)), aspect: aspect)
            send(movement)
        }, scroll: { delta, began in
            if began { send(pointer.position) }
            send(.scroll(dx: Double(delta.x) * 2, dy: Double(delta.y) * 2))
        }, click: { button in
            pointer.click(button).forEach(send)
            Haptics.tap(.light)
        }, drag: { down in
            guard down else { releaseDrag(); return }
            guard enabled, trackpad else { return }
            pointer.setDragging(true).forEach(send)
            Haptics.tap(.medium)
        })
        .accessibilityLabel("Mac trackpad")
        .accessibilityHint("Slide to move, tap to click, hold to drag. Use two fingers to scroll or right-click.")
    }

    private func directInput(_ event: InputEvent) {
        // UIKit may cancel a press while SwiftUI is changing modes.
        if case .pointerButton(_, false, _, _) = event {
            if !preview { connection.send(event) }
            return
        }
        guard enabled, !trackpad else { return }
        if case .pointerMove(let x, let y) = event { pointer.place(x: x, y: y) }
        if !preview { connection.send(event) }
    }

    private func send(_ event: InputEvent) {
        if enabled && trackpad && !preview { connection.send(event) }
    }

    private func releaseDrag() {
        let events = pointer.setDragging(false)
        if !preview { events.forEach { connection.send($0) } }
    }
}
