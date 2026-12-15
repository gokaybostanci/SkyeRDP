// A Windows PC's own Remote Desktop, view only. FreeRDP 3 runs on its own thread: it asks Windows for the session in
// `RDPScreen` (default 1920 x 1080, text at 200%), checks the PC's certificate with `RDPTrust` (trust on first use; a
// changed one is refused), and hands each finished picture to the screen. Milestone 2: the pointer and keys from
// `RDPInput` go to the PC (`send`), and a pointer the PC moves itself is reported (`onPointerMoved`). Linked only with
// the DUO_RDP switch.
#if DUO_RDP
import AVFoundation
import CoreMedia
import CoreVideo
import FreeRDP
import Foundation
import UIKit

final class RemoteDesktopSession: RDPOutput, @unchecked Sendable {
    enum State: Equatable {
        case connecting
        case live
        /// Ended, with the reason in plain words (nil: left on purpose) and, for a failed connect, what kind it was.
        case ended(String?, RDPFailure.Kind? = nil)
    }

    struct Target {
        /// The PC's name, for the failure words.
        var name: String = "The PC"
        var host: String
        var port: UInt16
        var user: String
        var password: String
        var screen: RDPScreen
        /// The certificate saved for this PC, if any (`MacEntry.rdpCertificate`).
        var savedCertificate: String?
    }


    /// Called on the main queue.
    var onState: (State) -> Void = { _ in }
    var onFrame: (CVPixelBuffer) -> Void = { _ in }
    /// Called on the session's own thread, which waits for the answer: true lets the certificate through. The screen
    /// asks the person on the first use; a changed certificate never reaches it (refused here).
    var askTrust: (_ fingerprint: String) -> Bool = { _ in false }
    /// A first-use certificate the person trusted: the screen saves it to the PC's entry.
    var trusted: (_ fingerprint: String) -> Void = { _ in }
    /// The PC moved the pointer itself (TS_POINTER_POSITION, e.g. an app warping it): on the main queue.
    var onPointerMoved: (Int, Int) -> Void = { _, _ in }
    private var live = false

    private let target: Target
    private var instance: UnsafeMutablePointer<freerdp>?
    private let lock = NSLock()
    private var stopping = false
    private var refusedChange = false
    private var pool: CVPixelBufferPool?
    private var poolSize = (w: 0, h: 0)
    /// A frame is on its way to the screen: newer paints wait for the next one (the screen never queues up).
    private var framePending = false
    // Session-thread-only dirty bit: deliver a paint skipped while the main queue was busy.
    private var repaintNeeded = false
    private var requestedSize: CGSize?
    /// The Windows scale (text size) sent with the next display resize; changed live from the quick settings.
    private var scale: RDPScreen
    private var resizeRequestedAt: TimeInterval = 0
    private var resizeWaitReported = false
    /// The real size, sent after a nudge (`RDPResizePlan`), once Windows has had time to apply the nudge.
    private var followUpSize: CGSize?
    /// Windows drops a layout that arrives while it is still applying the previous one: sends wait until then.
    private var resizeNotBefore: TimeInterval = 0
    var onResizeStatus: (String) -> Void = { _ in }
    /// Display resizing is not offered by this PC (or it refused), so a new scale needs a reconnect.
    var onResizeUnavailable: () -> Void = {}
    var onClipboardText: (String) -> Void = { _ in }
    /// A picture copied on the PC (decoded from its CF_DIB).
    var onClipboardImage: (Data) -> Void = { _ in }
    var onClipboardAcknowledged: (UInt64) -> Void = { _ in }
    var onClipboardAvailable: (Bool) -> Void = { _ in }
    private var clipboardWasAvailable = false

    func offerClipboard(_ text: String, token: UInt64) -> Bool { offerClipboard(.text(text), token: token) }

    /// Asks for the PC's clipboard again; it arrives through onClipboardText / onClipboardImage. False when the PC
    /// has nothing on it the phone can take.
    func fetchClipboard() -> Bool {
        lock.withLock {
            guard live, !stopping, let context = instance?.pointee.context else { return false }
            return duo_clipboard_refetch(duo_context_clipboard(context)) == 1
        }
    }

    /// Puts text or a picture on the PC's clipboard (CF_UNICODETEXT or CF_DIB).
    func offerClipboard(_ item: RDPClipItem, token: UInt64) -> Bool {
        let data: Data?, format: UInt32
        switch item {
        case let .text(text): data = RDPClipboardText.encode(text); format = 13
        case let .image(image): data = RDPClipboardImage.encode(image); format = 8
        }
        guard let data else { return false }
        return lock.withLock {
            guard live, !stopping, let context = instance?.pointee.context else { return false }
            return data.withUnsafeBytes { bytes in
                duo_clipboard_offer_format(duo_context_clipboard(context), bytes.bindMemory(to: UInt8.self).baseAddress,
                                           UInt32(data.count), format, token) == 1
            }
        }
    }

    private func pollClipboard(_ context: UnsafeMutablePointer<rdpContext>) {
        let clipboard = duo_context_clipboard(context)
        duo_clipboard_pump(clipboard)
        let available = duo_clipboard_available(clipboard) != 0
        if available != clipboardWasAvailable {
            clipboardWasAvailable = available
            DispatchQueue.main.async { self.onClipboardAvailable(available) }
        }
        var length: UInt32 = 0, format: UInt32 = 0
        if let bytes = duo_clipboard_take_remote_format(clipboard, &length, &format) {
            let data = Data(bytes: bytes, count: Int(length))
            duo_clipboard_release(bytes)
            if format == 8 {
                // Decoded off the session thread and the main thread both.
                DispatchQueue.global(qos: .userInitiated).async {
                    // PNG made here too: a screenshot takes a moment, which the main thread must not spend.
                    guard let png = RDPClipboardImage.decode(data)?.pngData() else { return }
                    DispatchQueue.main.async { self.onClipboardImage(png) }
                }
            } else if let text = RDPClipboardText.decode(data) {
                DispatchQueue.main.async { self.onClipboardText(text) }
            }
        }
        let token = duo_clipboard_take_ack(clipboard)
        if token != 0 { DispatchQueue.main.async { self.onClipboardAcknowledged(token) } }
    }

    /// Asks Windows for a display size (nil: nothing pending). `scaleOnly`: the size is the current one and only the
    /// scale changed, which Windows ignores in a same-size layout, so a size 2 pixels off goes first.
    func requestDesktopSize(_ size: CGSize?, textSize: RDPScreen.TextSize? = nil, scaleOnly: Bool = false) {
        lock.withLock {
            if let textSize { scale.textSize = textSize }
            let steps = size.map { RDPResizePlan.steps(for: $0, scaleOnly: scaleOnly) } ?? []
            requestedSize = steps.first
            followUpSize = steps.count > 1 ? steps[1] : nil
            resizeRequestedAt = ProcessInfo.processInfo.systemUptime
            resizeWaitReported = false
        }
    }

    private func sendPendingResize(_ context: UnsafeMutablePointer<rdpContext>) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let pending = lock.withLock({ () -> (CGSize, RDPScreen)? in
            guard now >= resizeNotBefore else { return nil }
            return requestedSize.map { ($0, scale) }
        }) else { return }
        let (size, screen) = pending
        let result = duo_display_resize(context, UInt32(size.width), UInt32(size.height),
                                        screen.desktopScale, screen.deviceScale)
        if result == 0 {
            let notify = lock.withLock { () -> Bool in
                guard requestedSize == size, !resizeWaitReported,
                      ProcessInfo.processInfo.systemUptime - resizeRequestedAt > 5 else { return false }
                resizeWaitReported = true
                return true
            }
            if notify { DispatchQueue.main.async {
                self.onResizeStatus("Display resize unavailable; keeping current size")
                self.onResizeUnavailable()
            } }
            return
        }
        let more = lock.withLock { () -> Bool in
            guard requestedSize == size else { return true }
            requestedSize = result == 1 ? followUpSize : nil
            followUpSize = nil
            resizeNotBefore = now + RDPResizePlan.settle
            return requestedSize != nil
        }
        if more { return }
        DispatchQueue.main.async {
            self.onResizeStatus(result == 1 ? "Size requested" : "Keeping current size — server rejected resize")
            if result != 1 { self.onResizeUnavailable() }
        }
    }

    // FreeRDP's callbacks are plain C functions: they find their session by the instance.
    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [UnsafeMutableRawPointer: RemoteDesktopSession] = [:]
    private static func session(_ i: UnsafeMutablePointer<freerdp>?) -> RemoteDesktopSession? {
        guard let i else { return nil }
        return registryLock.withLock { registry[UnsafeMutableRawPointer(i)] }
    }

    init(_ target: Target) { self.target = target; scale = target.screen }

    func start() {
        let t = Thread { [self] in run() }
        t.name = "remote-desktop"
        t.qualityOfService = .userInitiated
        t.start()
    }

    /// Leaves the session (Back, or the app locked). Windows keeps it, disconnected, with its apps running.
    func stop() {
        lock.withLock {
            stopping = true
            if let ctx = instance?.pointee.context { _ = freerdp_abort_connect_context(ctx) }
        }
    }

    private func report(_ s: State) {
        lock.withLock { live = s == .live }
        DispatchQueue.main.async { self.onState(s) }
    }

    /// One input event to the PC (`RDPInput`), only while the session is live. FreeRDP's input calls are made under
    /// the session's lock, so the session thread cannot free the instance meanwhile.
    func send(_ event: RDPEvent) {
        lock.withLock {
            guard live, !stopping, let input = instance?.pointee.context?.pointee.input else { return }
            switch event {
            case let .mouse(flags, x, y): _ = freerdp_input_send_mouse_event(input, flags, x, y)
            case let .key(flags, code): _ = freerdp_input_send_keyboard_event(input, flags, code)
            case let .unicode(flags, code): _ = freerdp_input_send_unicode_keyboard_event(input, flags, code)
            }
        }
    }

    /// The settings for `screen`, as FreeRDP's own client sets them; split out so a test can check them without a PC.
    static let fastGraphicsKey = "rdp.fastGraphics"
    static let soundKey = "rdp.sound"

    /// Lets the PC's sound play, also with the ring/silent switch on silent, alongside other apps' sound.
    static func startAudio() {
        guard UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
    }

    static func stopAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    static func apply(_ t: Target, to settings: UnsafeMutablePointer<rdpSettings>?) -> Bool {
        var ok = true
        ok = ok && freerdp_settings_set_string(settings, FreeRDP_ServerHostname, t.host)
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_ServerPort, UInt32(t.port))
        ok = ok && freerdp_settings_set_string(settings, FreeRDP_Username, t.user)
        ok = ok && freerdp_settings_set_string(settings, FreeRDP_Password, t.password)
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_DesktopWidth, t.screen.width)
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_DesktopHeight, t.screen.height)
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_DesktopScaleFactor, t.screen.desktopScale)
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_DeviceScaleFactor, t.screen.deviceScale)
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_ColorDepth, 32)
        // One monitor, always (plan §2): the session's, not the PC's.
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_UseMultimon, false)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_SupportDisplayControl, true)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_DynamicResolutionUpdate, true)
        // NLA (Windows requires it by default), with TLS as Windows' own fallback; never plain RDP security.
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_NlaSecurity, true)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_TlsSecurity, true)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_RdpSecurity, false)
        // Our own trust-on-first-use check decides (RDPTrust); it answers "this connection only", so FreeRDP stores none.
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_CertificateCallbackPreferPEM, true)
        // Milestone 1 draws the classic bitmap and RemoteFX updates with FreeRDP's own GDI; the graphics pipeline
        // (H.264 through VideoToolbox) needs the dynamic channels and comes with the input milestone.
        // The graphics pipeline, as Windows' own client: only what changed is sent, well compressed, so typing
        // shows at once. The classic bitmap updates it replaces sent large uncompressed-looking tiles and lagged.
        // H.264 stays off (decoded on the processor here: the progressive and ClearCodec codecs are used).
        // Faster Graphics off (Settings) goes back to the classic updates.
        let wanted = UserDefaults.standard.object(forKey: fastGraphicsKey) as? Bool ?? true
        let gfx = wanted && duo_gfx_available() == 1
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_SupportGraphicsPipeline, gfx)
        if gfx {
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxH264, false)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxAVC444, false)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxAVC444v2, false)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxProgressive, true)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxProgressiveV2, true)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxPlanar, true)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxSmallCache, true)
            ok = ok && freerdp_settings_set_bool(settings, FreeRDP_GfxThinClient, false)
        }
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_RemoteFxCodec, true)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_FastPathOutput, true)
        // The layout Windows gives the session: Turkish Q when the PC keyboard is set to it (its keys send scan
        // codes, so Windows' layout makes Ğ Ü Ş İ Ö Ç), else US.
        let turkish = (UserDefaults.standard.string(forKey: "rdp.pcKeyboard.layout") ?? "turkish") == "turkish"
        ok = ok && freerdp_settings_set_uint32(settings, FreeRDP_KeyboardLayout, turkish ? 0x41F : 0x409)
        // The PC's sound plays on this iPhone (rdpsnd, plain PCM, through an AudioUnit); PC Sound off in Settings
        // leaves it on the PC. No drive or file redirection.
        let sound = UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_AudioPlayback, sound)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_RemoteConsoleAudio, !sound)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_RedirectClipboard, true)
        // Less for Windows to draw and send: no wallpaper, no window contents while dragging, no menu animations.
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_DisableWallpaper, true)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_DisableFullWindowDrag, true)
        ok = ok && freerdp_settings_set_bool(settings, FreeRDP_DisableMenuAnims, true)
        return ok
    }

    private func run() {
        guard let inst = freerdp_new() else { report(.ended("Remote Desktop could not start.")); return }
        let key = UnsafeMutableRawPointer(inst)
        Self.registryLock.withLock { Self.registry[key] = self }
        defer {
            Self.registryLock.withLock { Self.registry[key] = nil }
            lock.withLock { instance = nil }
            freerdp_context_free(inst)
            freerdp_free(inst)
        }
        inst.pointee.PostConnect = { i in
            guard let i, let ctx = i.pointee.context else { return false }
            // BGRA, so the picture goes to the screen as it is.
            guard gdi_init(i, RemoteDesktopSession.bgra32) else { return false }
            ctx.pointee.update.pointee.EndPaint = { c in
                guard let c else { return false }
                if let session = RemoteDesktopSession.session(c.pointee.instance) {
                    session.repaintNeeded = true
                    session.painted(c)
                }
                return true
            }
            ctx.pointee.update.pointee.pointer.pointee.PointerPosition = { c, p in
                guard let c, let p, let s = RemoteDesktopSession.session(c.pointee.instance) else { return true }
                let x = Int(p.pointee.xPos), y = Int(p.pointee.yPos)
                DispatchQueue.main.async { s.onPointerMoved(x, y) }
                return true
            }
            ctx.pointee.update.pointee.DesktopResize = { c in
                guard let c, let gdi = c.pointee.gdi, let s = c.pointee.settings else { return false }
                return ObjCBool(gdi_resize(gdi, freerdp_settings_get_uint32(s, FreeRDP_DesktopWidth),
                                  freerdp_settings_get_uint32(s, FreeRDP_DesktopHeight)))
            }
            return true
        }
        inst.pointee.PostDisconnect = { i in
            if let i { gdi_free(i) }
        }
        inst.pointee.VerifyCertificateEx = { i, _, _, _, _, _, fp, flags in
            guard let s = RemoteDesktopSession.session(i), let fp else { return 0 }
            return s.verify(String(cString: fp), isPEM: flags & DWORD(VERIFY_CERT_FLAG_FP_IS_PEM) != 0)
        }
        inst.pointee.VerifyChangedCertificateEx = { i, _, _, _, _, _, fp, _, _, _, flags in
            guard let s = RemoteDesktopSession.session(i), let fp else { return 0 }
            return s.verify(String(cString: fp), isPEM: flags & DWORD(VERIFY_CERT_FLAG_FP_IS_PEM) != 0)
        }
        duo_display_install(inst)
        guard freerdp_context_new(inst), let ctx = inst.pointee.context else {
            report(.ended("Remote Desktop could not start."))
            return
        }
        guard Self.apply(target, to: ctx.pointee.settings) else { report(.ended("Remote Desktop could not start.")); return }
        let go = lock.withLock { () -> Bool in
            instance = inst
            return !stopping
        }
        guard go else { report(.ended(nil)); return }
        report(.connecting)
        guard freerdp_connect(inst) else {
            if lock.withLock({ stopping }) { report(.ended(nil)); return }
            let (kind, words) = failure(freerdp_get_last_error(ctx))
            report(.ended(words, kind))
            return
        }
        Self.startAudio()
        report(.live)
        var handles = [HANDLE?](repeating: nil, count: 64)
        while !lock.withLock({ stopping }), !freerdp_shall_disconnect_context(ctx) {
            let n = freerdp_get_event_handles(ctx, &handles, 64)
            if n == 0 { break }
            // A frame held back while the last one was being shown is drawn within a few milliseconds, not after
            // the full wait.
            _ = WaitForMultipleObjects(n, &handles, false, repaintNeeded ? 8 : 100)
            if !freerdp_check_event_handles(ctx) { break }
            sendPendingResize(ctx)
            pollClipboard(ctx)
            if repaintNeeded { painted(ctx) }
        }
        let leftOnPurpose = lock.withLock { () -> Bool in live = false; return stopping }
        Self.stopAudio()
        _ = freerdp_disconnect(inst)
        report(.ended(leftOnPurpose ? nil : "Lost the connection."))
    }

    /// PIXEL_FORMAT_BGRA32 (FreeRDP's codec/color.h macro, which Swift cannot import).
    static let bgra32: UInt32 = (32 << 24) | (4 << 16) | (8 << 12) | (8 << 8) | (8 << 4) | 8

    /// The certificate check (plan §4). 2 = accept for this connection only (FreeRDP stores nothing); 0 = refuse.
    private func verify(_ raw: String, isPEM: Bool) -> DWORD {
        let fp = RDPTrust.fingerprint(fromFreeRDP: raw, isPEM: isPEM)
        switch RDPTrust.decide(saved: target.savedCertificate, presented: fp) {
        case .known:
            return 2
        case .changed:
            lock.withLock { refusedChange = true }
            return 0
        case let .askFirstTime(fingerprint):
            guard askTrust(fingerprint) else { return 0 }
            DispatchQueue.main.async { self.trusted(fingerprint) }
            return 2
        }
    }

    /// Why the connect failed, in plain words (milestone 3, `RDPFailure`). A transport failure asks the PC's port
    /// once more (a short TCP connect, on this thread) to tell "Remote Desktop off" from "not reachable".
    private func failure(_ code: UInt32) -> (RDPFailure.Kind, String) {
        let changed = lock.withLock { refusedChange }
        let kind = RDPFailure.kind(code: code, refusedChange: changed) {
            RDPReach.probe(host: target.host, port: target.port)
        }
        let detail = kind == .other ? String(cString: freerdp_get_last_error_string(code)) : ""
        return (kind, RDPFailure.words(kind, name: target.name, port: target.port, detail: detail))
    }

    /// One finished paint: copy the desktop into a pixel buffer for the screen (only when the last one was shown).
    private func painted(_ ctx: UnsafeMutablePointer<rdpContext>) {
        guard let gdi = ctx.pointee.gdi, let src = gdi.pointee.primary_buffer else { return }
        let ready = lock.withLock { () -> Bool in
            if framePending { return false }
            framePending = true
            return true
        }
        guard ready else { return }
        repaintNeeded = false
        let w = Int(gdi.pointee.width), h = Int(gdi.pointee.height), srcStride = Int(gdi.pointee.stride)
        if pool == nil || poolSize != (w, h) {
            let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                          kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                                          kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p
            poolSize = (w, h)
        }
        var pb: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let pb else {
            repaintNeeded = true
            lock.withLock { framePending = false }
            return
        }
        CVPixelBufferLockBaseAddress(pb, [])
        if let dst = CVPixelBufferGetBaseAddress(pb) {
            let dstStride = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<h {
                memcpy(dst + y * dstStride, src + y * srcStride, min(srcStride, dstStride, w * 4))
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        DispatchQueue.main.async {
            self.onFrame(pb)
            self.lock.withLock { self.framePending = false }
        }
    }
}
#endif

#if DUO_RDP
extension RemoteDesktopSession.Target {
    /// The connect request for a saved PC: its port, user name, Screen (Size and Text Size, read at each connect, so a
    /// change in its ⓘ settings is used the next time) and saved certificate, with the password typed now.
    init(_ e: MacEntry, host: String, password: String) {
        self.init(name: e.name, host: host, port: e.rdpPortValue, user: e.rdpUser ?? "", password: password, screen: e.rdpScreen,
                  savedCertificate: e.rdpCertificate)
    }
}
/// The display layouts sent for one resize. Windows ignores a layout of the size it already has, even when the scale
/// in it is new, so a scale-only change goes as a size 2 pixels narrower (wider at the 200-pixel floor) first, then
/// the real size. Layouts are spaced by `settle`, as Windows drops one that arrives mid-resize.
enum RDPResizePlan {
    static let settle: TimeInterval = 1.2

    static func steps(for size: CGSize, scaleOnly: Bool) -> [CGSize] {
        guard scaleOnly else { return [size] }
        let nudged = CGSize(width: size.width - 2 >= 200 ? size.width - 2 : size.width + 2, height: size.height)
        return [nudged, size]
    }
}
#endif
