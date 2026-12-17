// A PC's Remote Desktop screen. Milestone 1: the password typed each time (saved passwords are milestone 3), the
// takeover notice before each connect, a plain first-use trust prompt, and the PC's picture where a Mac's picture goes.
// Milestone 2: the SAME controls a Mac's session has, in the same places, driving the PC through `RDPInput`: the
// trackpad, the button column, the keys and Duo Desktop's keyboard, the system keyboard as Unicode, ⌃ ⌥ ⌘ as Ctrl, Alt
// and ⊞; Whole Screen and Follow Pointer; sideways as for a Mac. Laid out as the JetKVM-only screen is (the same parts
// the Mac session uses). Milestone 3: the saved password (Remember Password, behind the app lock), so a remembered PC
// connects with no typing; the full trust prompt; plain failure words; and coming back from the background reconnects
// to the same Windows session with no prompt. Linked only with DUO_RDP.
#if DUO_RDP
import AVFoundation
import SwiftUI
import UIKit

/// The session's input engines: the Mac session's own (`SessionParts`) on an `RDPInput`.
@MainActor
final class RDPControls {
    let input = RDPInput()
    let parts: SessionParts
    let keyboard: TouchKeyboardModel

    init(screen: RDPScreen) {
        parts = SessionParts(sink: input)
        keyboard = TouchKeyboardModel(engine: parts.keyboard.engine)
        let w = Int(screen.width), h = Int(screen.height)
        input.canvas = (w, h)
        parts.setCanvas(width: w, height: h, fullWidth: w)
        parts.trackpad.adopt(x: w / 2, y: h / 2)
        let input = input
        parts.keyboard.engine.typeText = { [weak input] c in input?.type(c) }
        // Milestone 4: the band's keys send Windows shortcuts and show Ctrl, Alt, ⊞ and Ctrl Alt Del.
        parts.keyboard.engine.target = .windows
    }

    /// Accept only the server's actual dimensions, never a pending resize request.
    func resize(width: Int, height: Int) {
        guard width > 0, height > 0,
              input.canvas.width != width || input.canvas.height != height else { return }
        releaseAll()
        input.canvas = (width, height)
        parts.setCanvas(width: width, height: height, fullWidth: width)
    }

    /// Lets go of every held key, modifier and button on the PC.
    func releaseAll() {
        parts.releaseAll()
        input.releaseAll()
    }
}

struct RemoteDesktopScreen: View {
    let entry: MacEntry
    let store: MacStore
    let leave: () -> Void

    enum Phase: Equatable {
        case password
        case connecting
        case live
        case ended(String?)
    }

    @State private var phase: Phase = .password
    @State private var password = ""
    @State private var takeover = false
    @State private var trustFingerprint: String?
    @State private var session: RemoteDesktopSession?
    @State private var picture = RDPPictureView()
    /// The session thread waits here for the trust answer.
    @State private var trustAnswer = TrustAnswer()
    /// Remember Password, as shown under the password field (the PC's setting; on by default).
    @State private var remember = true
    /// Said above the password field: why it is asked again (e.g. the saved one was not accepted).
    @State private var notice: String?
    /// The password this screen signed in with, in memory only while the screen is open, so coming back from the
    /// background needs no prompt even with Remember Password off. Dropped on leaving and on a wrong password.
    @State private var held = RDPHeld()
    /// The app left while the picture was live: coming back reconnects (plan §3).
    @State private var resumeOnReturn = false
    @State private var controls: RDPControls
    /// Whole Screen or Follow Pointer (a normal iPhone upright: Follow Pointer, as for a Mac).
    @State private var view: SessionView
    @State private var keyboardInset: CGFloat = 0
    @State private var keyboardTop: CGFloat?
    @State private var scrollMode = false
    /// The whole PC keyboard (Turkish Q or US, with the number pad) in place of the system keyboard.
    @State private var pcKeyboard = false
    @State private var pcKeys = PCKeyboardModel()
    @AppStorage("rdp.pcKeyboard.view") private var pcViewRaw = PCKeyboardView.full.rawValue
    @State private var displayedZoom: CGFloat = 1
    @State private var nativeMouse = RDPNativeMouse()
    @State private var phoneClipboard = RDPPhoneClipboard()
    @State private var clipboardReady = false
    @State private var clipboardToken: UInt64 = 0
    @State private var pendingPaste: UInt64?
    @State private var pendingClipboardSend: UInt64?
    @State private var pendingClipboardKind = "Text"
    @State private var clipboardNotice: String?
    /// Off by default: the PC keeps its own clipboard until the clipboard button sends the phone's.
    @AppStorage("rdp.clipboard.autoSend.v2") private var autoClipboard = false
    /// A short note over the desktop ("Sent to PC clipboard", "Picture copied from PC").
    @State private var clipToast: String?
    @State private var showingTVHelp = false
    @State private var tvMirroringOn = false
    @State private var forcedFit = false
    @ObservedObject private var tv = RDPTVDisplay.shared
    @AppStorage(KeySequences.storageKey) private var panelSequencesRaw = ""
    /// Set by the Copy from PC button: until then, what arrives from the PC is announced.
    @State private var announcePCCopyUntil = Date.distantPast
    /// Keyboard up: zoom the picture on the pointer instead of squeezing the desktop above the keyboard.
    @AppStorage("rdp.keyboard.zoom") private var zoomTyping = false
    /// The graphics pipeline; applies at the next connection (changing it reconnects).
    @AppStorage(RemoteDesktopSession.fastGraphicsKey) private var fastGraphics = true
    @AppStorage(RemoteDesktopSession.soundKey) private var pcSound = true
    @State private var more = false
    @State private var typing = true
    @State private var wideTyping = false
    @State private var wideNow = false
    @AppStorage("rdp.directTouch") private var directTouch = false
    @State private var resizeWork: DispatchWorkItem?
    @State private var resizeStatus = ""
    @State private var help = false
    /// Settings → Key Shortcuts is open.
    @State private var editShortcuts = false
    @State private var editShortcutsFromKeys = false
    /// The Windows scale (text size) the session last asked for, so a change alone sends a new display layout.
    @State private var sentTextSize: RDPScreen.TextSize?
    /// Keeps the desktop out from under the display's rounded corners and camera area (on by default).
    @AppStorage("rdp.keepClearOfCorners") private var keepClear = true
    /// The window's safe area, read from UIKit because this screen ignores it to draw edge to edge.
    @State private var windowSafe = UIEdgeInsets.zero
    /// A new scale was sent and not yet seen through: if this PC cannot resize live, it reconnects with it.
    @State private var scalePending = false
    /// Checks after a resize that Windows took the size asked for (it can drop one mid-fold), and asks again.
    @State private var resizeCheck: DispatchWorkItem?
    @State private var resizeRetries = 0
    @AppStorage(TrackpadSide.storageKey) private var trackpadSide: TrackpadSide = .standard
    private let normalPhone = PhoneKind.current

    init(entry: MacEntry, store: MacStore, leave: @escaping () -> Void) {
        self.entry = entry
        self.store = store
        self.leave = leave
        _controls = State(initialValue: RDPControls(screen: (store.entry(entry.id) ?? entry).rdpScreen))
        _view = State(initialValue: .regular)
    }

    private var current: MacEntry { store.entry(entry.id) ?? entry }
    private var live: Bool { phase == .live || SimulatorSwitches.rdpDemo }
    private var parts: SessionParts { controls.parts }
    /// The system keyboard or the PC keyboard is up.
    private var typingUp: Bool { keyboardInset > 0 || pcKeyboard }
    /// Duo Desktop's keyboard works live and at the password prompt (the band and trackpad only live).
    private var keyboardOn: Bool { live || phase == .password }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let wide = SessionLayout.isHorizontal(proxy.size)
                systemKeyboardLayout(proxy.size, originY: proxy.frame(in: .global).minY, up: wide ? $wideTyping : $typing)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .background {
                    // The window's own safe area, reported whenever it changes: a turn, a fold, the other screen.
                    SafeAreaReader { if windowSafe != $0 { windowSafe = $0 } }
                        .allowsHitTesting(false)
                }
                .onChange(of: wide, initial: true) { _, now in
                    if wideNow != now { wideNow = now }
                    // Turning lets go of every held key and button and puts the keyboard away (as a Mac's session).
                    controls.releaseAll()
                    wideTyping = false
                    picture.gestures.cancel()
                    picture.follow = !directTouch && !now && view == .centred
                }
            }
            .ignoresSafeArea(.all)
            .background {
                KeyboardGuideReader(onChange: { keyboardInset = $0 }, onWindowTop: { keyboardTop = $0 })
                    .ignoresSafeArea()
            }
            .onChange(of: typingUp) { _, up in
                // Default: the whole desktop is shown smaller in the area above the keyboard, at once. Windows keeps
                // its size: resizing it took a second or two every time the keyboard came or went. With Zoom In
                // While Typing on, the picture zooms on the pointer instead.
                picture.zoomForKeyboard = up && zoomTyping
                if up && zoomTyping { picture.gestures.cancel(); picture.follow = true } else { picture.resetViewport() }
                forcedFit = false
                scheduleResize()
            }
            .onChange(of: pcKeyboard) { _, on in
                if on { typing = false; wideTyping = false } else { pcKeys.releaseAll() }
            }
            .onChange(of: typing) { _, on in if on { pcKeyboard = false } }
            .onChange(of: wideTyping) { _, on in if on { pcKeyboard = false } }
            .ignoresSafeArea(.keyboard)
            .background(Color.black)
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .toolbar(.hidden, for: .navigationBar)
        }
        .alert("Connect to \(entry.name)?", isPresented: $takeover) {
            Button("Connect") { connect(with: pendingPassword(), typed: pendingTyped) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(RDPTrust.takeoverText(entry.name))
        }
        .alert("Trust \(entry.name)?", isPresented: Binding(get: { trustFingerprint != nil },
                                                            set: { if !$0 { answerTrust(false) } })) {
            Button("Trust and Connect") { answerTrust(true) }
            Button("Cancel", role: .cancel) { answerTrust(false) }
        } message: {
            Text(RDPTrust.firstUseText(name: entry.name, address: hostAddress ?? "", fingerprint: trustFingerprint ?? ""))
        }
        .onAppear { followScreenOnce(); wire(); nativeMouse.engine = parts.trackpad; nativeMouse.start(); nativeMouse.enabled = live; start() }
        .onDisappear {
            nativeMouse.stop()
            pendingPaste = nil
            if store.entry(entry.id) != nil, let frame = picture.lastFrame {
                ConnectionPreviews.shared.save(frame, for: entry.id)
            }
            resizeWork?.cancel(); resizeWork = nil
            picture.onBoundsChange = nil
            picture.gestures.enabled = false
            nativeMouse.enabled = false
            pcKeys.releaseAll()
            controls.releaseAll(); session?.stop(); held.password = nil
        }
        .onChange(of: directTouch) { _, value in
            controls.releaseAll()
            picture.gestures.direct = value
            picture.follow = !value && !wideNow && view == .centred
        }
        .onChange(of: live, initial: true) { _, value in
            picture.gestures.enabled = value; nativeMouse.enabled = value
            if !value { clipboardReady = false; pendingPaste = nil }
        }
        .onChange(of: scrollMode) { _, value in
            if value { parts.trackpad.pressScroll() } else { parts.trackpad.releaseScroll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in syncPhoneClipboard() }
        .alert("Clipboard", isPresented: Binding(get: { clipboardNotice != nil }, set: { if !$0 { clipboardNotice = nil } })) {
            Button("OK", role: .cancel) { clipboardNotice = nil }
        } message: { Text(clipboardNotice ?? "") }
        .onChange(of: current.rdpSize) { _, _ in scheduleResize() }
        // A TV connected or gone, or the desktop moved to it or back: Windows takes that screen's size, and on the
        // TV the phone is a trackpad.
        .onChange(of: tv.active) { _, on in
            if on { directTouch = false; picture.resetViewport() }
            scheduleResize()
            if on { showToast("Desktop on the TV: this iPhone is the trackpad.") }
        }
        .alert(tvMirroringOn ? "Start Screen Mirroring again" : "Show the desktop on a TV", isPresented: $showingTVHelp) {
            Button("OK", role: .cancel) {}
        } message: {
            if tvMirroringOn {
                Text("Screen Mirroring is on, but the TV was not handed to SKY RDP. Open Control Center, tap Screen Mirroring, tap Stop Mirroring, then choose your TV again with SKY RDP open.\n\n(\(tv.diagnosis))")
            } else {
                Text("Open Control Center, tap Screen Mirroring and choose your Apple TV or AirPlay TV. The PC's desktop then fills the TV and this iPhone becomes its trackpad and keyboard. Tap this button again to switch between the TV and the iPhone.")
            }
        }
        .onChange(of: current.rdpTextSize) { _, _ in applyScale() }
        .sheet(isPresented: $editShortcuts) { KeySequenceEditor() }
        .alert("Desktop controls", isPresented: $help) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Touch mode: tap to click; hold for right-click; hold then move to drag. Slide one finger to scroll Windows. Pinch to zoom and move two fingers to pan the picture. Use Fit Screen to reset. Trackpad mode uses the entire desktop: move one finger to move the pointer, tap to click, hold still or tap with two fingers to right-click, and slide two fingers to scroll.")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            pcKeys.releaseAll()
            picture.gestures.enabled = false
            nativeMouse.enabled = false
            controls.releaseAll()
        }
        // Leaving for the background (iOS stops the link) or locking: Windows keeps the session, disconnected; coming
        // back reconnects to it (plan §3).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            leaveForNow()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppAccess.changed)) { note in
            guard let st = note.object as? AppAccess.State else { return }
            if st == .locked { leaveForNow() } else if st == .open { comeBack() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            picture.gestures.enabled = live && AppAccess.isOpen
            nativeMouse.enabled = live && AppAccess.isOpen
            if AppAccess.isOpen { comeBack(); syncPhoneClipboard() }
        }
        .onChange(of: phase, initial: true) { _, now in
            // At the password prompt, Duo Desktop's keyboard types into the Password field and Return connects.
            // (`--rdp-demo` shows the live desktop over the password phase: its keys go to the PC, as live.)
            controls.input.prompt = now == .password && !SimulatorSwitches.rdpDemo ? { key in
                if key.apply(to: &password) { askThenConnect() }
            } : nil
        }
        .onChange(of: trackpadSide) { _, _ in controls.releaseAll() }
        .onChange(of: view) { _, new in
            controls.releaseAll()
            more = false
            picture.gestures.cancel()
            picture.follow = !directTouch && !wideNow && new == .centred
        }
    }

    /// PCs added while 1920 × 1080 was the default kept it as their setting, so the desktop never followed the screen
    /// (a turn, the Duo folding). Once per PC, that one becomes Automatic; a size chosen later is left alone.
    private func followScreenOnce() {
        let key = "rdp.followScreen.done"
        var done = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let id = "\(entry.id)"
        guard !done.contains(id) else { return }
        done.insert(id)
        UserDefaults.standard.set(Array(done), forKey: key)
        if current.rdpSize == .hd1080 { store.update(entry.id) { $0.rdpSize = .automatic } }
    }

    /// The pointer drawn on the picture, and Follow Pointer, from the position sent and the one the PC reports.
    private func wire() {
        let pic = picture
        picture.canvas = controls.input.canvas
        picture.follow = !directTouch && view == .centred
        picture.gestures.engine = parts.touch
        let input = controls.input
        pcKeys.send = { [weak input] scan, ext, up in input?.sendScan(scan, extended: ext, up: up) }
        picture.gestures.direct = directTouch
        picture.gestures.enabled = live
        picture.onBoundsChange = { scheduleResize() }
        picture.onZoomChanged = { displayedZoom = $0 }
        picture.onMouseHover = { [nativeMouse] over in nativeMouse.overDesktop = over }
        controls.input.onPointer = { [weak pic] x, y in
            pic?.pointer(x: x, y: y)
            RDPTVDisplay.shared.pointer(x: x, y: y)
        }
        pic.pointer(x: controls.input.canvas.width / 2, y: controls.input.canvas.height / 2)
        #if targetEnvironment(simulator)
        if SimulatorSwitches.rdpDemo { pic.showDemo() }
        if SimulatorSwitches.rdpDemo, SimulatorSwitches.keyboardUp {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { wideTyping = true }
        }
        // `--more-on` (milestone 4 pictures): the "…" page shown (normal iPhone).
        if SimulatorSwitches.rdpDemo, SimulatorSwitches.moreOn {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                more = true
                // `--fkeys-on` also: the F-keys half (normal iPhone: "…" then its own "more" key).
                if ProcessInfo.processInfo.arguments.contains("--fkeys-on") { controls.parts.keyboard.functionKeys = true }
            }
        }
        #endif
    }

    // MARK: Layouts (as JetKVMOnlyScreen and SessionScreen)

    /// The picture area: the PC's picture, and over it, while not live, the sign-in / connecting / ended panel.
    private func pictureArea(clear: EdgeInsets) -> some View {
        ZStack {
            Color.black
            RDPPicture(view: picture)
                .opacity(live && !tv.active ? 1 : 0)
                // Automatic resolution sizes Windows to this smaller area, so nothing lands under a corner.
                .padding(clear)
                .accessibilityIdentifier("rdpPicture")
            if live && !directTouch {
                TrackpadView(engine: parts.trackpad, longPressRightClick: true,
                             ignoresIndirectPointer: nativeMouse.connected,
                             onMouseHover: { nativeMouse.overDesktop = $0 },
                             onPinchBegan: { picture.viewport.pinchFocus = nil },
                             onPinch: { factor, anchor in
                                 scrollMode = false
                                 picture.beginManualViewport()
                                 picture.viewport.magnify(by: factor, at: anchor, in: picture.bounds.size, scale: picture.screenScale)
                                 picture.updateViewport()
                             })
                    .accessibilityIdentifier("rdpFullScreenTrackpad")
                    .accessibilityValue("Zoom \(Int(displayedZoom * 100)) percent")
            }
            if !live { panel }
            if live && tv.active {
                // The phone is the trackpad: the desktop is on the TV.
                VStack(spacing: 10) {
                    Image(systemName: "tv").font(.system(size: 44, weight: .light))
                    Text("Desktop on the TV").font(.title3.weight(.semibold))
                    Text("Move the pointer here like a trackpad: tap to click, two fingers to scroll. Keys are along the bottom; the keyboard button opens the full keyboard.")
                        .font(.callout).multilineTextAlignment(.center).frame(maxWidth: 280)
                }
                .foregroundStyle(.white.opacity(0.55))
                .allowsHitTesting(false)
                .accessibilityIdentifier("rdpOnTV")
                // A touch bar along the bottom: the keys used most while looking at the TV, and the person's
                // shortcuts, so no keyboard has to be opened for them.
                VStack {
                    Spacer()
                    tvTouchBar
                }
            }
            if let clipToast {
                VStack {
                    Text(clipToast)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, max(clear.top, 12))
                        .accessibilityIdentifier("rdpClipToast")
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .clipped()
    }

    private func scheduleResize(retry: Bool = false) {
        resizeWork?.cancel()
        resizeCheck?.cancel(); resizeCheck = nil
        if !retry { resizeRetries = 0 }
        session?.requestDesktopSize(nil)
        guard live else { return }
        // With a keyboard up the desktop keeps its size (the picture is fitted or zoomed instead), so Windows does
        // not rearrange every time a keyboard comes and goes. Folding and turning the phone still resize it.
        // The Fit Screen button asks for it with a keyboard up too.
        // On a TV, the TV's size, whatever the phone shows.
        guard tv.active || forcedFit || ((SimulatorSwitches.keyboardInset ?? keyboardInset) == 0 && !pcKeyboard) else { return }
        let requested: CGSize
        if current.rdpSize == .automatic, tv.active, let pixels = tv.pixels,
           let size = RDPAutoResolution.pixels(for: pixels, scale: 1) {
            requested = size
        } else if current.rdpSize == .automatic {
            guard let size = RDPAutoResolution.pixels(for: picture.bounds.size, scale: picture.screenScale) else { return }
            requested = size
        } else {
            requested = CGSize(width: Int(current.rdpScreen.width), height: Int(current.rdpScreen.height))
        }
        let active = session
        let text = current.rdpScreen.textSize
        if requested.width == CGFloat(picture.canvas.width), requested.height == CGFloat(picture.canvas.height),
           text == sentTextSize {
            resizeStatus = "\(picture.canvas.width) × \(picture.canvas.height)"
            return
        }
        resizeStatus = "Waiting for display support; current size is kept if unavailable"
        let sameSize = requested.width == CGFloat(picture.canvas.width) && requested.height == CGFloat(picture.canvas.height)
        let work = DispatchWorkItem {
            guard let active, session === active else { return }
            if text != sentTextSize { scalePending = true }
            active.requestDesktopSize(requested, textSize: text, scaleOnly: sameSize)
            sentTextSize = text
            resizeWork = nil
            // Windows can drop a layout that comes mid-resize (folding sends several): check, and ask again.
            let check = DispatchWorkItem {
                guard live, session === active, resizeRetries < 3 else { return }
                if requested.width != CGFloat(picture.canvas.width) || requested.height != CGFloat(picture.canvas.height) {
                    resizeRetries += 1
                    scheduleResize(retry: true)
                } else {
                    scalePending = false
                }
            }
            resizeCheck = check
            DispatchQueue.main.asyncAfter(deadline: .now() + RDPResizePlan.settle * 2 + 1, execute: check)
        }
        resizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// A new scale (Settings → Scale): Windows takes the scale when a session connects, and leaves a live session's
    /// as it is, so the app reconnects to the same Windows session at once (a few seconds, no password asked).
    private func applyScale() {
        guard live, session != nil, held.password != nil, current.rdpScreen.textSize != sentTextSize else {
            scheduleResize()
            return
        }
        resizeStatus = "Applying \(current.rdpScreen.textSize.label)…"
        scalePending = true
        reconnectForScale()
    }

    /// This PC cannot change its display live: a new scale takes a quick reconnect to the same Windows session.
    private func reconnectForScale() {
        guard scalePending, live, let pw = held.password else { return }
        scalePending = false
        controls.releaseAll()
        controls.input.output = nil
        session?.stop()
        connect(with: pw, typed: false)
    }

    /// The desktop occupies the complete screen. Floating controls reserve no layout space.
    private func systemKeyboardLayout(_ size: CGSize, originY: CGFloat, up: Binding<Bool>) -> some View {
        let pcView = PCKeyboardView(rawValue: pcViewRaw) ?? .full
        // The home indicator's strip stays clear below the keys.
        let pcBottom = keepClear ? windowSafe.bottom : 0
        let pcHeight = pcKeyboard && live
            ? PCKeyboardPanel.height(unit: PCKeyboardPanel.unit(width: size.width, screenHeight: size.height, view: pcView))
                + pcBottom : 0
        let inset = pcHeight > 0 ? pcHeight : (SimulatorSwitches.keyboardInset ?? keyboardInset)
        let height = pcHeight > 0 ? max(0, size.height - pcHeight)
            : inset > 0 ? max(0, min(size.height, (keyboardTop ?? (originY + size.height - inset)) - originY)) : size.height
        let visible = CGSize(width: size.width, height: height)
        let clear = keepClear ? RDPCornerClearance.insets(safe: windowSafe, keyboardUp: inset > 0, upright: size.height > size.width) : EdgeInsets()
        let inner = CGSize(width: max(0, visible.width - clear.leading - clear.trailing),
                           height: max(0, visible.height - clear.top - clear.bottom))
        return VStack(spacing: 0) {
            pictureArea(clear: clear)
                .frame(width: visible.width, height: visible.height)
                .overlay { controlsOverlay(up: up, inner: inner, clear: clear) }
            if pcHeight > 0 {
                PCKeyboardPanel(model: pcKeys, width: size.width, screenHeight: size.height,
                                shortcuts: AnyView(KeySequenceButtons(engine: parts.keyboard.engine)),
                                switchToSystem: { pcKeyboard = false; up.wrappedValue = true }) { pcKeyboard = false }
                    .padding(.bottom, pcBottom)
                    .background(KeyLook.panel)
                    .frame(height: pcHeight, alignment: .top)
            }
        }
        .frame(width: size.width, height: pcHeight > 0 ? size.height : visible.height, alignment: .top)
        .background {
            MacTypingField(up: up, state: parts.keyboard, pinned: false, macKeysBar: true,
                           barKeys: Self.keyboardBarKeys,
                           barLeading: AnyView(HStack(spacing: 6) {
                               // The same keyboard button, its other face: the full PC keyboard.
                               Button { pcKeyboard = true } label: {
                                   Label("PC", systemImage: "keyboard.badge.ellipsis")
                                       .font(.system(size: 14, weight: .semibold))
                                       .padding(.horizontal, 10).frame(minHeight: KeyMetrics.height)
                                       .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                               }
                               .buttonStyle(.plain)
                               .accessibilityLabel("Switch to PC Keyboard").accessibilityIdentifier("switchToPCKeyboard")
                               KeySequenceButtons(engine: parts.keyboard.engine)
                           }),
                           keyboardType: .default)
                .frame(width: 1, height: 1)
        }
    }

    private func controlsOverlay(up: Binding<Bool>, inner: CGSize, clear: EdgeInsets) -> some View {
                RDPFloatingControls(size: inner, keyboard: up, pcKeyboard: $pcKeyboard, directTouch: $directTouch, scroll: $scrollMode,
                                    clipboardReady: true,
                                    sendClipboard: sendPhoneClipboard, copyFromPC: copyFromPC, fitDesktop: fitDesktop,
                                    tvConnected: tv.connected, onTV: tv.active, toggleTV: toggleTV,
                                    shortcuts: KeySequences.load(panelSequencesRaw).map { RDPPanelShortcut(id: $0.id.uuidString, title: $0.title) },
                                    runShortcut: { id in
                                        if let s = KeySequences.load(panelSequencesRaw).first(where: { $0.id.uuidString == id }) {
                                            KeySequences.send(s, with: parts.keyboard.engine)
                                        }
                                    }, fit: { picture.resetViewport() },
                                    back: goBack, release: { controls.releaseAll() }, extra: {
                    Toggle("Sync iPhone Copies Automatically", isOn: $autoClipboard)
                    Picker("Resolution", selection: Binding(get: { current.rdpSize ?? .default },
                        set: { value in store.update(entry.id) { $0.rdpSize = value } })) {
                        ForEach(RDPScreen.Size.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Scale", selection: Binding(get: { current.rdpTextSize ?? .default },
                        set: { value in store.update(entry.id) { $0.rdpTextSize = value } })) {
                        ForEach(RDPScreen.TextSize.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Keep Clear of Screen Corners", isOn: $keepClear)
                    Toggle("Zoom In While Typing", isOn: $zoomTyping)
                    Toggle("Faster Graphics (Next Connection)", isOn: $fastGraphics)
                    Toggle("PC Sound on iPhone (Next Connection)", isOn: $pcSound)
                    if !resizeStatus.isEmpty { Text(resizeStatus) }
                    Text(clipboardReady ? "Clipboard: connected to the PC" : "Clipboard: not offered by the PC")
                    Button("Key Shortcuts…", systemImage: "command") { editShortcuts = true }
                    Button("Touch Help") { help = true }
                }, extraKeys: AnyView(specialKeys))
                .padding(clear)
    }

    /// The PC keys in a row above the system keyboard, so they are at hand while typing (it scrolls sideways where
    /// the screen is narrow; the Duo shows most at once). Ctrl Alt Del stays under Special Keys.
    static let keyboardBarKeys: [MacKey] = [
        MacKeyboardLayout.escape, MacKeyboardLayout.tab, MacKeyboardLayout.controlKey, MacKeyboardLayout.optionKey,
        MacKeyboardLayout.commandKey, MacKeyboardLayout.shiftKey, MacKeyboardLayout.left, MacKeyboardLayout.up,
        MacKeyboardLayout.down, MacKeyboardLayout.right, SpecialKeysLayout.forwardDelete, SpecialKeysLayout.home,
        SpecialKeysLayout.end, SpecialKeysLayout.pageUp, SpecialKeysLayout.pageDown,
    ] + MacKeyboardLayout.functionKeys

    private var specialKeys: some View {
        VStack(spacing: 10) {
            Text("PC Keys").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44)), count: 5), spacing: 8) {
                ForEach(MacKeysBar.keys + [MacKeyboardLayout.shiftKey, SpecialKeysLayout.forwardDelete,
                         SpecialKeysLayout.home, SpecialKeysLayout.end, SpecialKeysLayout.pageUp, SpecialKeysLayout.pageDown]
                        + MacKeyboardLayout.functionKeys) { key in
                    KeyCap(state: parts.keyboard, key: key).frame(width: 44, height: 44)
                }
            }
            CtrlAltDelKey { parts.keyboard.engine.sendCtrlAltDel($0) }.frame(width: 96, height: 44)
            Text("My Shortcuts").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { KeySequenceButtons(engine: parts.keyboard.engine) }.padding(.horizontal, 8)
            }
            Button("Edit Shortcuts…") { editShortcutsFromKeys = true }
                // Opened from inside the Special Keys sheet, so it is that sheet's own.
                .sheet(isPresented: $editShortcutsFromKeys) { KeySequenceEditor() }
        }
    }

    private func syncPhoneClipboard() {
        guard live, clipboardReady, AppAccess.isOpen,
              let text = phoneClipboard.changedText(automatic: autoClipboard) else { return }
        sendClipboard(text, paste: false)
    }

    /// The clipboard button: whatever the phone holds (a picture, else text) onto the PC's clipboard.
    private func sendPhoneClipboard() {
        guard live else { return }
        guard clipboardReady else {
            showToast("The PC's clipboard is not available. Allow clipboard redirection on Windows.")
            return
        }
        guard let item = phoneClipboard.current() else {
            showToast("The iPhone clipboard is empty.")
            return
        }
        clipboardToken &+= 1
        let token = clipboardToken
        pendingClipboardSend = token
        let kind: String
        if case .image = item { kind = "Picture" } else { kind = "Text" }
        guard session?.offerClipboard(item, token: token) == true else {
            pendingClipboardSend = nil
            showToast("\(kind) could not be sent (too large, or the PC's clipboard is off).")
            return
        }
        pendingClipboardKind = kind
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if pendingClipboardSend == token {
                pendingClipboardSend = nil
                clipboardNotice = "The PC did not take the clipboard. Check that clipboard redirection is allowed on Windows."
            }
        }
    }

    /// The Copy from PC button: Ctrl+C on the PC (its selection is copied there), then its clipboard comes here.
    private func copyFromPC() {
        guard live else { return }
        guard clipboardReady else {
            showToast("The PC's clipboard is not available. Allow clipboard redirection on Windows.")
            return
        }
        announcePCCopyUntil = Date().addingTimeInterval(4)
        // Left Ctrl 1D, C 2E.
        controls.input.sendScan(0x1D, extended: false, up: false)
        controls.input.sendScan(0x2E, extended: false, up: false)
        controls.input.sendScan(0x2E, extended: false, up: true)
        controls.input.sendScan(0x1D, extended: false, up: true)
        // Nothing selected leaves the PC's clipboard as it was: bring what it already holds.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard live, Date() < announcePCCopyUntil else { return }
            if session?.fetchClipboard() != true {
                announcePCCopyUntil = .distantPast
                showToast("Nothing to copy: select something on the PC first.")
            }
        }
    }

    /// The Fit Screen button: the Windows desktop takes the size of the area in view now. With a keyboard up that
    /// is the area above it; when the keyboard goes, the desktop goes back to the whole screen.
    private func fitDesktop() {
        guard live else { return }
        forcedFit = true
        picture.resetViewport()
        scheduleResize()
        showToast("Fitting the desktop to this area…")
    }

    /// The touch bar shown on the phone while the desktop is on a TV.
    private var tvTouchBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tvKey("Esc", scan: 0x01)
                tvKey("Tab", scan: 0x0F)
                tvKey("⌫", scan: 0x0E)
                tvKey("⏎", scan: 0x1C, wide: true)
                tvKey("←", scan: 0x4B, extended: true)
                tvKey("↑", scan: 0x48, extended: true)
                tvKey("↓", scan: 0x50, extended: true)
                tvKey("→", scan: 0x4D, extended: true)
                Button { tvRightClick() } label: {
                    Label("Right Click", systemImage: "cursorarrow.click.2").labelStyle(.titleAndIcon)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tvRightClick")
                KeySequenceButtons(engine: parts.keyboard.engine)
            }
            .padding(.horizontal, 10)
        }
        .foregroundStyle(.white)
        .frame(height: 56)
        .background(.ultraThinMaterial.opacity(0.9))
        .accessibilityIdentifier("tvTouchBar")
    }

    private func tvKey(_ title: String, scan: UInt8, extended: Bool = false, wide: Bool = false) -> some View {
        Button {
            KeyFeedback.tap()
            controls.input.sendScan(scan, extended: extended, up: false)
            controls.input.sendScan(scan, extended: extended, up: true)
        } label: {
            Text(title).font(.system(size: 17, weight: .semibold))
                .frame(minWidth: wide ? 64 : 46, minHeight: 44)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// A right click where the pointer is.
    private func tvRightClick() {
        KeyFeedback.tap()
        let p = controls.parts.trackpad.pixel
        controls.input.sendInput(kind: InputKind.buttonDown, x: p.0, y: p.1, a: 0, b: 1)
        controls.input.sendInput(kind: InputKind.buttonUp, x: p.0, y: p.1, a: 0, b: 1)
    }

    /// The TV button: with a TV connected, the desktop goes to it (or back to the phone); without one, how to
    /// connect one, as iOS lets only Control Center start Screen Mirroring.
    private func toggleTV() {
        if !tv.connected { tv.findTV() }
        guard tv.connected else {
            // Mirroring on, but no TV handed to the app: it needs starting again.
            tvMirroringOn = UIScreen.screens.count > 1
            showingTVHelp = true
            return
        }
        tv.setEnabled(!tv.enabled)
        if tv.enabled { directTouch = false }
        showToast(tv.enabled ? "Desktop on the TV: this iPhone is the trackpad." : "Desktop back on the iPhone.")
    }

    private func showToast(_ text: String) {
        withAnimation { clipToast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if clipToast == text { withAnimation { clipToast = nil } }
        }
    }

    private func sendClipboard(_ text: String, paste: Bool) {
        clipboardToken &+= 1
        let token = clipboardToken
        if paste { pendingPaste = token }
        guard live, session?.offerClipboard(text, token: token) == true else {
            pendingPaste = nil
            if paste { clipboardNotice = "Text clipboard is unavailable or the text exceeds 2 MB." }
            return
        }
        if paste {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                if pendingPaste == token {
                    pendingPaste = nil
                    clipboardNotice = "The PC did not acknowledge the clipboard. Check that clipboard redirection is allowed on Windows."
                }
            }
        }
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 16) {
            switch phase {
            case .password:
                Text("Sign in to \(entry.name) as \(current.rdpUser ?? "")")
                    .font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                if let notice {
                    Text(notice).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .accessibilityIdentifier("rdpNotice")
                }
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
                    .frame(maxWidth: 360)
                    .submitLabel(.go)
                    .onSubmit(askThenConnect)
                    // Upright, Duo Desktop's keyboard types into it (`RDPInput.prompt`), so it never takes the
                    // keyboard itself; sideways (no keyboard under the picture) a tap raises the system keyboard.
                    .allowsHitTesting(wideNow)
                    .accessibilityIdentifier("rdpPassword")
                Button("Connect", action: askThenConnect)
                    .buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty)
                    .accessibilityIdentifier("rdpConnect")
                Toggle("Remember Password", isOn: $remember)
                    .disabled(!lockOn)
                    .foregroundStyle(.white)
                    .frame(maxWidth: 360)
                    .accessibilityIdentifier("rdpRemember")
                Text(lockOn ? RDPSignIn.pinRule
                     : RDPSignIn.rememberFooter(appLockOn: false, lockHint: UnlockMethod.current.turnOnRequiredHint))
                    .font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Text("\(current.rdpScreen.size.label), text at \(current.rdpScreen.textSize.label)")
                    .font(.footnote).foregroundStyle(.white.opacity(0.7))
            case .connecting:
                ProgressView().tint(.white)
                Text("Connecting to \(entry.name)…").foregroundStyle(.white)
            case let .ended(why):
                Text(why ?? "Disconnected.").foregroundStyle(.white).multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .accessibilityIdentifier("rdpEnded")
                Button("Try Again") { start() }
                    .buttonStyle(.borderedProminent)
                OtherWaysOffer(entry: current, current: .screenSharing, onDark: true) { session?.stop() }
            case .live:
                EmptyView()
            }
        }
        .padding(24)
    }

    // MARK: Actions

    /// The view switch: Whole Screen and Follow Pointer change this screen's view; Terminal or JetKVM leave for
    /// their own screens (as `WayViewSwitch`).
    private func choose(_ v: SessionView) {
        guard v != view else { return }
        if v.way == .screenSharing { view = v; return }
        controls.releaseAll()
        session?.stop()
        ComputerNav.shared.open(current, view: v)
    }

    private var lockOn: Bool { RDPSignIn.canRemember(appLockOn: AppLock.isOn(in: .standard)) }
    private var hostAddress: String? { current.address(.tailscale) ?? current.address(.home) }

    /// Opening the screen, or Try Again: a remembered password connects with no typing; else the password field.
    private func start() {
        #if targetEnvironment(simulator)
        if let p = SimulatorSwitches.rdpPrompt { showPicturePrompt(p); return }
        #endif
        remember = lockOn && RDPSignIn.rememberOn(current)
        if let pw = held.password ?? RDPSignIn.saved(for: current, context: RDPSignIn.appLockContext()) {
            askThenConnect(password: pw, typed: false)
        } else {
            phase = .password
        }
    }

    /// The password waiting for the takeover alert's Connect (in memory only, cleared at connect).
    @State private var pending = RDPHeld()
    @State private var pendingTyped = true
    private func pendingPassword() -> String { defer { pending.password = nil }; return pending.password ?? "" }

    private func askThenConnect() { askThenConnect(password: password, typed: true) }

    private func askThenConnect(password pw: String, typed: Bool) {
        guard !pw.isEmpty else { return }
        if typed {
            // Remember Password as chosen under the field becomes the PC's setting.
            if lockOn, remember != RDPSignIn.rememberOn(current) { store.update(entry.id) { $0.rdpRememberPassword = remember } }
            if !remember { store.rdpPasswords.delete(pcID: entry.id) }
        }
        if RDPSignIn.asksTakeover(skip: current.rdpSkipTakeover == true, resuming: false) {
            pending.password = pw
            pendingTyped = typed
            takeover = true
        } else {
            connect(with: pw, typed: typed)
        }
    }

    /// The app left while live: let go of everything and leave the session (Windows keeps it, disconnected).
    private func leaveForNow() {
        guard phase == .live || phase == .connecting else { return }
        resumeOnReturn = true
        controls.releaseAll()
        session?.stop()
    }

    /// Back in front and unlocked: the same session, no prompt (no takeover notice, no password) when the password
    /// is to hand; else the password field.
    private func comeBack() {
        guard resumeOnReturn, AppAccess.isOpen else { return }
        resumeOnReturn = false
        switch RDPReturn.onReturn(wasLive: true, held: held.password,
                                  saved: { RDPSignIn.saved(for: current, context: RDPSignIn.appLockContext()) }) {
        case let .reconnect(pw): connect(with: pw, typed: false)
        case .askPassword: notice = nil; phase = .password
        case .nothing: break
        }
    }

    private func connect(with pw: String, typed: Bool) {
        // Nothing reaches the PC while the app is locked (as the JetKVM).
        guard AppAccess.isOpen, let host = hostAddress else {
            phase = .ended("Unlock the app, and check the PC's address in its settings.")
            return
        }
        guard !pw.isEmpty else { phase = .password; return }
        let e = current
        var target = RemoteDesktopSession.Target(e, host: host, password: pw)
        if target.screen.size == .automatic {
            target.screen.resolvedPixels = RDPAutoResolution.pixels(for: picture.bounds.size, scale: picture.screenScale)
        }
        let s = RemoteDesktopSession(target)
        sentTextSize = target.screen.textSize
        scalePending = false
        password = ""
        let answer = trustAnswer
        let controls = controls
        let held = held
        let keep = RDPSignIn.shouldSave(typed: typed, accepted: true, remember: typed ? remember : false,
                                        appLockOn: lockOn)
        s.onState = { [weak s] st in
            // A session this screen already left (e.g. before coming back) says nothing more.
            guard let s, session === s else { return }
            switch st {
            case .connecting: phase = .connecting
            case .live:
                phase = .live
                typing = false; wideTyping = false
                picture.resetViewport()
                scheduleResize()
                notice = nil
                controls.input.output = s
                held.password = pw
                // Saved only once Windows has accepted it: a wrong password is never kept.
                if keep { _ = store.rdpPasswords.save(pw, pcID: e.id) }
            case let .ended(why, kind):
                controls.releaseAll()
                controls.input.output = nil
                session = nil
                if kind == .wrongPassword {
                    // Never tried twice: the saved or held one goes, and the field asks again with the reason.
                    held.password = nil
                    if !typed { store.rdpPasswords.delete(pcID: e.id) }
                    notice = typed ? why : "Windows did not accept the saved password. Type it again. " + RDPSignIn.pinRule
                    phase = .password
                } else {
                    phase = .ended(why)
                }
            }
        }
        s.onClipboardAvailable = { [weak s] ready in
            guard let s, session === s else { return }
            clipboardReady = ready
            if ready { syncPhoneClipboard() }
        }
        s.onClipboardText = { [weak s] text in
            guard let s, session === s, live, AppAccess.isOpen else { return }
            phoneClipboard.receive(text)
            if Date() < announcePCCopyUntil {
                announcePCCopyUntil = .distantPast
                showToast("Text copied from the PC: paste it anywhere on the iPhone.")
            }
        }
        s.onClipboardImage = { [weak s] png in
            guard let s, session === s, live, AppAccess.isOpen else { return }
            phoneClipboard.receive(png: png)
            announcePCCopyUntil = .distantPast
            showToast("Picture copied from the PC: paste it anywhere on the iPhone.")
        }
        s.onClipboardAcknowledged = { [weak s] token in
            guard let s, session === s, live else { return }
            if pendingClipboardSend == token {
                pendingClipboardSend = nil
                showToast("\(pendingClipboardKind) is on the PC's clipboard: paste it there.")
                return
            }
            guard pendingPaste == token, AppAccess.isOpen else { return }
            pendingPaste = nil
            parts.keyboard.engine.sendShortcut(.paste)
        }
        s.onFrame = { [weak s, picture] pb in
            guard let s, session === s else { return }
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            if picture.canvas.width != w || picture.canvas.height != h {
                picture.gestures.cancel()
                controls.resize(width: w, height: h)
                picture.canvas = (w, h)
                let cursor = controls.parts.trackpad.pixel
                picture.pointer(x: cursor.0, y: cursor.1)
                resizeStatus = "\(w) × \(h)"
            }
            picture.show(pb)
            tv.show(pb)
        }
        s.onResizeStatus = { [weak s] status in
            guard let s, session === s else { return }
            resizeStatus = status
        }
        s.onResizeUnavailable = { [weak s] in
            guard let s, session === s else { return }
            reconnectForScale()
        }
        s.onPointerMoved = { [weak s, picture] x, y in
            guard let s, session === s else { return }
            // The PC moved the pointer itself: the trackpad carries on from there, and Follow Pointer follows it.
            controls.parts.trackpad.adopt(x: x, y: y)
            picture.pointer(x: x, y: y)
            tv.pointer(x: x, y: y)
        }
        s.askTrust = { fp in
            DispatchQueue.main.async { trustFingerprint = fp }
            return answer.wait()
        }
        s.trusted = { fp in store.update(e.id) { $0.rdpCertificate = fp } }
        session = s
        phase = .connecting
        s.start()
    }

    #if targetEnvironment(simulator)
    /// `--rdp-prompt WHAT` (simulator pictures): one prompt or failure message, made-up words, nothing connected.
    private func showPicturePrompt(_ what: String) {
        let name = entry.name, port = current.rdpPortValue
        let fp = (0..<32).map { String(format: "%02X", ($0 * 37 + 11) % 256) }.joined(separator: ":")
        func failed(_ k: RDPFailure.Kind) { phase = .ended(RDPFailure.words(k, name: name, port: port)) }
        switch what {
        case "trust": phase = .connecting; trustFingerprint = fp
        case "changed": failed(.certificateChanged)
        case "wrong-password":
            notice = RDPFailure.words(.wrongPassword, name: name, port: port); phase = .password
        case "not-allowed": failed(.notAllowed)
        case "rdp-off": failed(.remoteDesktopOff)
        case "not-reachable": failed(.notReachable)
        default: phase = .password
        }
    }
    #endif

    private func answerTrust(_ ok: Bool) {
        guard trustFingerprint != nil else { return }
        trustFingerprint = nil
        trustAnswer.give(ok)
    }

    private func goBack() {
        tv.clear()
        controls.releaseAll()
        resumeOnReturn = false
        held.password = nil
        session?.stop()
        trustAnswer.give(false)
        leave()
    }
}

/// The top bar, as a Mac session's: the Duo has Apple's own bar (`DuoTitleBar`: back, the name as the title, "Remote
/// Desktop" as the subtitle) and the views switch as its one trailing item; a normal iPhone the same bar with its views
/// drop-down. Hidden sideways.
struct RDPTopBar: ViewModifier {
    /// Upright the screen paints the system background behind the bar.
    static let behind = BarBackdrop.app
    let entry: MacEntry
    let normalPhone: Bool
    let hidden: Bool
    @Binding var view: SessionView
    let back: () -> Void

    private var choices: [SessionView] { SessionView.choices(for: entry, normalPhone: normalPhone) }

    func body(content: Content) -> some View {
        // One bar for the Duo and a normal iPhone; only the views control differs.
        content
            .modifier(DuoTitleBar(title: entry.name, subtitle: "Remote Desktop", hidden: hidden, behind: Self.behind, back: back) {
                EmptyView()
            })
            .toolbar {
                // The Duo always shows its switch; a normal iPhone's drop-down only when there is a choice.
                if !normalPhone || choices.count > 1 {
                    TopBarViewsItem { ViewSwitch(view: $view, choices: choices, normalPhone: normalPhone) }
                }
                TopBarStandIn(width: SimulatorSwitches.topBarReserve ?? 0)
            }
    }
}

/// How far the desktop keeps in from the display's edges so its corners (Start, a window's close button, the clock)
/// are not cut off by the rounded display corners or hidden by the camera area. Any iPhone, the Duo's outer screen
/// included.
enum RDPCornerClearance {
    /// Rounded iPhone displays have corner radii of about 39 to 62 pt; this covers the common ones.
    static let radius: CGFloat = 56

    /// How far in, on both axes, a rectangle's corner must sit to clear a display corner of `radius`: r(1 − 1/√2).
    static func corner(radius: CGFloat) -> CGFloat { (radius * (1 - 1 / 2.squareRoot())).rounded(.up) }

    /// The picture's insets. No safe area at all means square corners (a Home button): nothing to clear. The camera
    /// side and the status bar side keep their whole inset; the bottom (only the Home indicator) only the corner, or
    /// nothing with the keyboard up (the keyboard already covers the corners).
    /// Held upright, the sides keep only the corner: a side inset there (the Duo's outer screen reports a wide
    /// one) would leave a black band down the whole side of the desktop.
    static func insets(safe: UIEdgeInsets, keyboardUp: Bool, upright: Bool = false) -> EdgeInsets {
        guard max(safe.top, safe.bottom, safe.left, safe.right) > 0 else { return EdgeInsets() }
        let c = corner(radius: radius)
        return EdgeInsets(top: max(c, safe.top), leading: upright ? c : max(c, safe.left),
                          bottom: keyboardUp ? 0 : c, trailing: upright ? c : max(c, safe.right))
    }

    @MainActor static func windowSafeArea() -> UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first else { return .zero }
        return window.safeAreaInsets
    }
}

/// A password kept in memory only (never saved by this object), held by reference so SwiftUI does not copy it about.
final class RDPHeld {
    var password: String?
}

/// The trust prompt's answer, handed from the main thread to the waiting session thread.
final class TrustAnswer: @unchecked Sendable {
    private let sema = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value = false
    func give(_ ok: Bool) { lock.withLock { value = ok }; sema.signal() }
    func wait() -> Bool { sema.wait(); return lock.withLock { value } }
}

/// The PC's picture: an AVSampleBufferDisplayLayer (as the JetKVM's picture) placed by `RDPFollow`: aspect fit with
/// black edges (Whole Screen), or zoomed with the pointer kept in the middle (Follow Pointer). Our pointer arrow is
/// drawn over it at the position sent (Windows sends its pointer's shape apart from the picture).
final class RDPPictureView: UIView {
    var onZoomChanged: ((CGFloat) -> Void)?
    var onMouseHover: ((Bool) -> Void)?
    @objc private func mouseHovered(_ gesture: UIHoverGestureRecognizer) {
        onMouseHover?(gesture.state == .began || gesture.state == .changed)
    }
    private(set) var lastFrame: CVPixelBuffer?
    private let video = VideoView()
    private let arrow = UIImageView()
    var canvas = (width: 1920, height: 1080) {
        didSet {
            viewport.canvas = CGSize(width: canvas.width, height: canvas.height)
            setNeedsLayout()
        }
    }
    var viewport = RDPViewport()
    lazy var gestures = RDPGestures(picture: self)
    var onBoundsChange: (() -> Void)?
    private var lastBounds = CGSize.zero
    private var lastScale: CGFloat = 0
    /// The keyboard is up: the picture stays zoomed on the pointer, even as its area shrinks for the keyboard.
    var zoomForKeyboard = false
    var screenScale: CGFloat { window?.screen.scale ?? 3 }
    var displayedFrame: CGRect { video.frame }

    func remotePoint(_ point: CGPoint, clamp: Bool = false) -> (Int, Int)? {
        layoutIfNeeded()
        return DirectTouchEngine.canvasPoint(point, picture: video.frame,
            canvasWidth: canvas.width, canvasHeight: canvas.height, clamp: clamp)
    }

    func beginManualViewport() {
        if follow { viewport.zoom = PictureFit.centredZoom; viewport.pan = PictureFit.pan(
            centring: CGFloat(pointerAt.x), CGFloat(pointerAt.y), canvasWidth: canvas.width,
            canvasHeight: canvas.height, in: bounds.size, screenScale: screenScale, zoom: viewport.zoom) }
        follow = false
    }

    func updateViewport() {
        viewport.constrain(in: bounds.size, scale: screenScale)
        setNeedsLayout(); layoutIfNeeded()
        onZoomChanged?(viewport.zoom)
    }

    func resetViewport() {
        gestures.cancel()
        follow = zoomForKeyboard
        viewport.zoom = 1; viewport.pan = .zero
        updateViewport()
    }
    var follow = false { didSet { if follow != oldValue { setNeedsLayout() } } }
    private var pointerAt = (x: 960, y: 540)

    private final class VideoView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(mouseHovered(_:))))
        clipsToBounds = true
        video.display.videoGravity = .resize
        addSubview(video)
        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        arrow.image = UIImage(systemName: "cursorarrow", withConfiguration: cfg)?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        arrow.layer.shadowColor = UIColor.black.cgColor
        arrow.layer.shadowOpacity = 1
        arrow.layer.shadowRadius = 0.5
        arrow.layer.shadowOffset = .zero
        arrow.sizeToFit()
        addSubview(arrow)
    }
    required init?(coder: NSCoder) { fatalError() }

    func pointer(x: Int, y: Int) {
        pointerAt = (x, y)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A new size, or the same size on a screen of another density (the Duo's other screen).
        if lastBounds != bounds.size || lastScale != screenScale {
            gestures.cancel()
            lastBounds = bounds.size
            lastScale = screenScale
            viewport.zoom = 1; viewport.pan = .zero; follow = zoomForKeyboard
            DispatchQueue.main.async { [weak self] in self?.onZoomChanged?(1) }
            DispatchQueue.main.async { [weak self] in self?.onBoundsChange?() }
        }
        viewport.constrain(in: bounds.size, scale: screenScale)
        let f = follow ? RDPFollow.pictureFrame(canvasWidth: canvas.width, canvasHeight: canvas.height,
                         in: bounds.size, screenScale: screenScale, follow: true, pointer: pointerAt)
                       : viewport.frame(in: bounds.size, scale: screenScale)
        video.frame = f
        guard f.width > 0 else { return }
        let k = f.width / CGFloat(canvas.width)
        // The arrow's tip sits about 3 pt in from its image's top-left corner.
        arrow.frame.origin = CGPoint(x: f.minX + CGFloat(pointerAt.x) * k - 3, y: f.minY + CGFloat(pointerAt.y) * k - 2)
    }

    func show(_ pb: CVPixelBuffer) {
        lastFrame = pb
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        let display = video.display
        if display.sampleBufferRenderer.status == .failed { display.sampleBufferRenderer.flush() }
        display.sampleBufferRenderer.enqueue(sample)
    }

    #if targetEnvironment(simulator)
    /// `--rdp-demo` (simulator only, screenshots): a made-up Windows desktop, so the controls can be pictured
    /// without a PC. Nothing connects.
    func showDemo() {
        let size = CGSize(width: canvas.width, height: canvas.height)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor(red: 0.0, green: 0.35, blue: 0.65, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.12, alpha: 0.95).setFill()
            ctx.fill(CGRect(x: 0, y: size.height - 96, width: size.width, height: 96))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 360, y: 160, width: 1200, height: 640))
            UIColor(white: 0.93, alpha: 1).setFill()
            ctx.fill(CGRect(x: 360, y: 160, width: 1200, height: 64))
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.black]
            ("Untitled - Notepad" as NSString).draw(at: CGPoint(x: 384, y: 176), withAttributes: title)
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 36, weight: .regular),
                                                      .foregroundColor: UIColor.black]
            ("Typed on the phone, sent as Unicode." as NSString).draw(at: CGPoint(x: 392, y: 260), withAttributes: body)
            let start: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.white]
            ("⊞" as NSString).draw(at: CGPoint(x: size.width / 2 - 20, y: size.height - 76), withAttributes: start)
        }
        guard let cg = img.cgImage else { return }
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                                      kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        CVPixelBufferCreate(nil, canvas.width, canvas.height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard let pb else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: canvas.width, height: canvas.height,
                             bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                             space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            c.draw(cg, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        // Shown again after layout, so the layer has a size when the frame arrives.
        show(pb)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.show(pb) }
    }
    #endif
}

/// Reports the window's safe area each time it changes (a turn, a fold, moving to the Duo's other screen).
struct SafeAreaReader: UIViewRepresentable {
    let changed: (UIEdgeInsets) -> Void

    final class Probe: UIView {
        var changed: ((UIEdgeInsets) -> Void)?
        private var last: UIEdgeInsets?
        private func report() {
            let insets = window?.safeAreaInsets ?? .zero
            guard window != nil, insets != last else { return }
            last = insets
            let changed = changed
            DispatchQueue.main.async { changed?(insets) }
        }
        override func didMoveToWindow() { super.didMoveToWindow(); last = nil; report() }
        override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); report() }
        override func layoutSubviews() { super.layoutSubviews(); report() }
    }

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        v.changed = changed
        return v
    }
    func updateUIView(_ v: Probe, context: Context) { v.changed = changed }
}

struct RDPPicture: UIViewRepresentable {
    let view: RDPPictureView
    func makeUIView(context: Context) -> RDPPictureView { view }
    func updateUIView(_ uiView: RDPPictureView, context: Context) {}
}
#endif
