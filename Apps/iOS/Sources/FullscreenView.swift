import SwiftUI
import OtoniCore

/// A single video surface with mutually exclusive direct and indirect input.
struct FullscreenView: View {
    @ObservedObject var connection: HostConnection
    @ObservedObject var audio: SessionAudio
    @Binding var pointer: RemotePointer
    @Binding var trackpad: Bool
    @Binding var flatKeyboard: Bool
    var exitOnPortrait = false
    @AppStorage("preferLaptopKeyboard") private var preferLaptopKeyboard = true
    @State private var availableSize = CGSize.zero
    private var flatHeight: CGFloat? { FlatKeyboard.height(in: availableSize) }
    private var split: CGRect? {
        if let division { return division }
        guard flatKeyboard, !typing, let flatHeight else { return nil }
        return CGRect(x: 0, y: availableSize.height - flatHeight, width: availableSize.width, height: 0)
    }
    @State private var division: CGRect?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("pointerSpeed") private var pointerSpeed = 1.0
    @AppStorage("laptopLayout") private var layout = LaptopLayout.right
    @State private var gestureBridge = DesktopGestureBridge()
    @State private var zoomRequest = 0
    @State private var zoomed = false
    @State private var padOnly = false
    @AppStorage("swipeTyping") private var swipeTyping = true
    private var deckPad: Bool { split != nil && (padOnly || layout.hasPad) }
    private var padEnabled: Bool { canType && (trackpad || deckPad) && !typing }
    @State private var precision = false
    @State private var collapsed = false
    @State private var typing = false
    @State private var draft = ""
    @FocusState private var keyboardFocused: Bool

    private var canType: Bool {
        enabled && !connection.switchingDisplay && connection.hostInfo?.permissions.accessibility != false
    }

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
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ZStack {
                RemoteScreenView(track: connection.videoTrack, image: connection.glanceImage,
                                 sink: connection.media == .relayed ? connection.videoSink : nil,
                                 sinkSize: connection.relayedVideoSize, interactive: enabled && (!trackpad || deckPad) && !typing && !pointer.dragging,
                                 pointer: trackpad || deckPad ? pointer : nil,
                                 fill: fill && split == nil, gestures: gestureBridge, onDesktopGesture: desktopGesture,
                                 zoomRequest: zoomRequest, zoomTarget: pointer,
                                 zoomChanged: { zoomed = $0 }, send: directInput)
                if preview {
                    FakeDesktop().aspectRatio(1.6, contentMode: .fit).allowsHitTesting(false)
                }
                if trackpad && !deckPad && padEnabled { pad }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .ignoresSafeArea(split == nil ? .all : [], edges: .all)
            .frame(height: split.map { max(0, $0.minY - 4) })

            VStack(spacing: 0) {
                if let division = split {
                    laptopDeck
                        .padding(.top, division.maxY + 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    Spacer(minLength: 0)
                    if typing {
                        VStack(spacing: 4) {
                            if draft.utf8.count > 4096 {
                                Text("Send up to 4 KB at a time.").font(.footnote)
                            }
                            HStack(spacing: 4) {
                                if audio.expanded {
                                    tool("mic.fill", "Stop talking", active: true) { audio.toggle() }
                                }
                                MacTextEntry(draft: $draft, focused: $keyboardFocused, send: sendKey,
                                             closeEntry: { typing = false })
                                    .task {
                                        await Task.yield()
                                        if !Task.isCancelled && canType { keyboardFocused = true }
                                    }
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: 620)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                        .padding(6)
                    } else {
                        dock
                    }
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: flatKeyboard)
        .onChange(of: canType) { _, allowed in if !allowed { dockControl = false } }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            availableSize = size
        }
        .onChange(of: split != nil) { _, _ in releaseDrag() }
        .onGeometryChange(for: CGRect?.self) { $0.laptopDivision } action: { fold in
            let wasFolded = division != nil
            division = fold
            guard wasFolded != (fold != nil) else { return }
            releaseDrag()
            typing = false
            keyboardFocused = false
            if wasFolded { flatKeyboard = preferLaptopKeyboard }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onChange(of: keyboardFocused) { _, focused in
            if !focused { typing = false }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: flatKeyboard)
        .onChange(of: canType) { _, allowed in
            if !allowed { keyboardFocused = false; typing = false }
        }
        .onChange(of: layout) { _, _ in releaseDrag() }
        .onChange(of: padOnly) { _, _ in
            releaseDrag()
            Haptics.tap(.light)
        }
        .onChange(of: padEnabled) { _, active in if !active { releaseDrag() } }
        .onChange(of: trackpad) { _, _ in
            releaseDrag()
            Haptics.tap(.light)
        }
        .onChange(of: enabled) { _, active in if !active { releaseDrag() } }
        .onDisappear { releaseDrag() }
        .onChange(of: verticalSizeClass) { _, c in
            releaseDrag()
            if c == .regular, split == nil, exitOnPortrait { dismiss() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            if exitOnPortrait, split == nil, UIDevice.current.orientation == .portrait { dismiss() }
        }
        .onChange(of: connection.phase) { _, p in if p != .streaming && !preview { dismiss() } }
    }

    private var laptopDeck: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                tool("xmark", "Exit full screen") { dismiss() }
                if division == nil {
                    tool("chevron.down", "Hide lower panel") {
                        releaseDrag()
                        flatKeyboard = false
                    }
                }
                ViewThatFits(in: .horizontal) {
                    Picker("Lower panel", selection: $padOnly) {
                        Text("Keyboard").tag(false)
                        Text("Trackpad").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 194)
                    tool(padOnly ? "keyboard" : "cursorarrow.motionlines",
                         padOnly ? "Show Mac keyboard" : "Show large trackpad") { padOnly.toggle() }
                }
                Menu {
                    Toggle("Swipe typing", isOn: $swipeTyping)
                    Picker("Keyboard layout", selection: $layout) {
                        ForEach(LaptopLayout.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    if !deckPad {
                        Picker("Upper screen", selection: $trackpad) {
                            Text("Tap to click").tag(false)
                            Text("Trackpad").tag(true)
                        }
                    }
                    if division == nil {
                        Button {
                            releaseDrag()
                            typing = true
                        } label: {
                            Label("Use iPhone keyboard", systemImage: "iphone")
                        }
                        .disabled(!canType)
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: 44, height: 44)
                        .background(.thinMaterial, in: Circle())
                }
                .accessibilityLabel("Keyboard layout and controls")
                .accessibilityValue(layout.rawValue)
                .tint(.white)
                zoomTool
                if trackpad || deckPad {
                    tool("scope", "Precision mode", active: precision) { precision.toggle() }
                }
                Spacer(minLength: 0)
                if working { StopButton(connection: connection, compact: true) }
                if connection.voice?.available == true {
                    tool(audio.expanded ? "mic.fill" : "mic", audio.expanded ? "Mute" : "Talk",
                         active: audio.expanded) { audio.toggle() }
                }
            }
            if padOnly {
                deckTrackpad(large: true)
                FullscreenKeys(active: canType, openKeyboard: { padOnly = false }, send: sendKey)
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 8) {
                        if layout == .left { deckTrackpad(large: false).frame(width: proxy.size.width * 0.23) }
                        LaptopKeyboard(layout: layout, active: canType, send: sendKey, pointer: pointer)
                            .id(layout)
                        if layout == .right { deckTrackpad(large: false).frame(width: proxy.size.width * 0.23) }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.075))
    }

    private func deckTrackpad(large: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16)
                .fill(pointer.dragging ? Palette.sageDeep : Color.white.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.22)))
            VStack(spacing: 6) {
                Image(systemName: "cursorarrow.motionlines").font(.title2)
                if large {
                    Text(pointer.dragging ? "Lift to drop" : "Tap to click · Hold to drag")
                        .font(.subheadline.weight(.medium))
                    Text("Two fingers to scroll or right-click").font(.footnote)
                }
            }
            .foregroundStyle(.white.opacity(0.65))
            .allowsHitTesting(false)
            if padEnabled { pad }
        }
    }

    private var zoomTool: some View {
        tool(zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass",
             zoomed ? "Fit desktop" : "Zoom at pointer", active: zoomed) {
            zoomRequest &+= 1
        }
    }

    private func sendKey(_ event: InputEvent) {
        guard canType, !preview else { return }
        connection.send(event)
    }

    @AppStorage("fullscreenDockKeys") private var dockKeys = "escape,tab,enter"
    @AppStorage("fullscreenFill") private var fill = false
    @State private var showingKeys = false
    @State private var dockControl = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func openKeyboard() {
        guard canType else { return }
        releaseDrag()
        dockControl = false
        if division != nil { padOnly = false }
        else if preferLaptopKeyboard && flatHeight != nil {
            padOnly = false
            flatKeyboard = true
        } else { typing = true }
    }

    private func desktopGesture(_ gesture: DesktopGesture) {
        guard canType, !pointer.dragging else { return }
        if let shortcut = gesture.shortcut { sendKey(shortcut) }
        else { openKeyboard() }
        Haptics.tap(.light)
    }

    private var dock: some View {
        VStack(spacing: 5) {
            if let error = audio.voiceError {
                Text(error).font(.caption).multilineTextAlignment(.center)
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 0) {
                if !collapsed {
                    if availableSize.width > 500 {
                        dockButton("xmark", "Exit full screen") { dismiss() }
                        divider
                    }
                    dockButton(trackpad ? "cursorarrow.motionlines" : "hand.tap", trackpad ? "Switch to direct taps" : "Use trackpad", active: trackpad) {
                        trackpad.toggle()
                    }
                    dockButton(zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass", zoomed ? "Fit desktop" : "Zoom at pointer", active: zoomed) {
                        if fill && zoomed { fill = false } else { zoomRequest &+= 1 }
                    }
                    if !working {
                        dockButton("keyboard", "Show keyboard", action: openKeyboard).disabled(!canType)
                        if flatHeight != nil {
                            dockButton("rectangle.and.hand.point.up.left", "Large trackpad") {
                                releaseDrag()
                                padOnly = true
                                flatKeyboard = true
                            }
                        }
                        divider
                        if availableSize.width > 500 {
                            Button("Ctrl") { dockControl.toggle() }
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .background(dockControl ? Palette.mint : Color.clear, in: Circle())
                                .foregroundStyle(dockControl ? Color.black : .white)
                                .disabled(!canType)
                        }
                        let keys = DockShortcuts.keys(dockKeys)
                        if !keys.isEmpty {
                            let room = max(44, availableSize.width - (availableSize.width > 500 ? 400 : 243))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 0) {
                                    ForEach(keys, id: \.self) { item in
                                        Button {
                                            sendShortcut(item)
                                        } label: {
                                            Text(item == .enter ? "↵" : item.title)
                                                .font(.system(size: item == .enter ? 22 : 14, weight: .semibold))
                                                .lineLimit(1).minimumScaleFactor(0.65)
                                                .frame(width: 44, height: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .accessibilityLabel(item.accessibleTitle)
                                    }
                                }
                            }
                            .frame(width: min(room, CGFloat(keys.count) * 44), height: 44)
                            .disabled(!canType)
                        }
                    }
                }
                if working {
                    dockButton("stop.fill", "Stop task", active: true) { connection.send(.action(.stopAgent)) }
                }
                if audio.expanded || (!collapsed && connection.voice?.available == true) {
                    dockButton(audio.expanded ? "mic.fill" : "mic", audio.expanded ? "Mute" : "Talk", active: audio.expanded) {
                        if audio.permissionDenied && !audio.expanded, let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        } else { audio.toggle() }
                    }
                }
                if collapsed {
                    dockButton("chevron.up", "Show dock") { collapsed = false }
                } else {
                    dockMenu
                }
            }
            .font(.system(size: 17, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(5)
            .glassEffect(.regular.tint(.black.opacity(0.48)), in: .capsule)
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
                let d = value.translation
                guard abs(d.height) > abs(d.width) * 1.5 else { return }
                if d.height < -32 {
                    if collapsed { collapsed = false } else { openKeyboard() }
                } else if d.height > 30 { collapsed = true }
            })
        }
        .padding(.bottom, 10)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: collapsed)
        .sheet(isPresented: $showingKeys) {
            NavigationStack {
                List {
                    Section("Tap to pin or remove") {
                        ForEach(RemoteKey.allCases, id: \.self) { key in
                            Button {
                                dockKeys = DockShortcuts.toggle(key, in: dockKeys)
                            } label: {
                                HStack {
                                    Text(key.title).monospaced().frame(width: 68)
                                    Text(key.accessibleTitle)
                                    Spacer()
                                    if DockShortcuts.keys(dockKeys).contains(key) { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                    Button("Restore default shortcuts") { dockKeys = "escape,tab,enter" }
                }
                .navigationTitle("Dock shortcuts")
                .toolbar { Button("Done") { showingKeys = false } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 21).padding(.horizontal, 3)
    }

    private func dockButton(_ icon: String, _ label: String, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap(.light)
            action()
        } label: {
            Image(systemName: icon)
                .foregroundStyle(active ? Color.black : .white)
                .frame(width: 44, height: 44)
                .background(active ? Palette.mint : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(Text(label))
    }

    private func sendShortcut(_ item: RemoteKey) {
        guard canType else { return }
        if dockControl, case .key(let key, let mods) = item.event, mods.isEmpty {
            sendKey(.key(key: key, modifiers: [.control]))
        } else { sendKey(item.event) }
        dockControl = false
        Haptics.tap(.light)
    }

    private var dockMenu: some View {
        Menu {
            Text(connection.statusText)
            Toggle("Fill screen", isOn: $fill)
            Toggle("Precision pointer", isOn: $precision)
            if flatHeight != nil {
                Button("iPhone keyboard", systemImage: "iphone") { releaseDrag(); typing = true }
                    .disabled(!canType)
            }
            if let info = connection.hostInfo, info.supportsDisplaySelection == true, info.displays.count > 1 {
                Menu("Display", systemImage: "display") {
                    ForEach(info.displays) { display in
                        Button(display.name) { connection.selectDisplay(display) }
                    }
                }
            }
            Section {
                Button("Previous desktop", systemImage: "arrow.left") { desktopGesture(.previous) }
                Button("Next desktop", systemImage: "arrow.right") { desktopGesture(.next) }
                Toggle("Control for next key", isOn: $dockControl)
                Menu("More keys", systemImage: "keyboard") {
                    Button("Shift + Tab") { sendKey(.key(key: .named(.tab), modifiers: [.shift])) }
                    Button("Shift + Enter") { sendKey(.key(key: .named(.return), modifiers: [.shift])) }
                    ForEach(RemoteKey.allCases, id: \.self) { key in
                        Button(key.accessibleTitle) { sendShortcut(key) }
                    }
                }
            }.disabled(!canType)
            Button("Customize dock", systemImage: "slider.horizontal.3") { showingKeys = true }
            Button("Hide dock", systemImage: "chevron.down") { collapsed = true }
            Button("Exit full screen", systemImage: "xmark") { dismiss() }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Circle())
        }
        .accessibilityLabel("Remote options")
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
            guard padEnabled else { return }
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
            guard padEnabled else { return }
            pointer.setDragging(true).forEach(send)
            Haptics.tap(.medium)
        }, desktopGesture: desktopGesture, pinch: { factor in
            gestureBridge.screen?.pinch(factor)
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
        guard enabled, !trackpad || deckPad else { return }
        if case .pointerMove(let x, let y) = event { pointer.place(x: x, y: y) }
        if !preview { connection.send(event) }
    }

    private func send(_ event: InputEvent) {
        if padEnabled && !preview { connection.send(event) }
    }

    private func releaseDrag() {
        let events = pointer.setDragging(false)
        if !preview { events.forEach { connection.send($0) } }
    }
}

// Active horizontal divisions are supplied only while the inner display is folded.
// Use the local frame so safe-area insets and an off-center hinge are respected.
extension GeometryProxy {
    var laptopDivision: CGRect? {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            return reservedRegions(kind: .division).first { region in
                let rect = region.frame
                return region.isActive && rect.width > rect.height &&
                    rect.width >= size.width * 0.5 && rect.minY > 0 && rect.maxY < size.height
            }?.frame
        }
        #endif
        return nil
    }
}
