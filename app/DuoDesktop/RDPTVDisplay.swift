// The PC's desktop on a TV: with AirPlay Screen Mirroring (or a cable) iOS gives the app the TV as a second,
// non-interactive screen. The desktop is drawn there at the TV's own size and the phone becomes its trackpad and
// keyboard. Linked only with DUO_RDP.
import UIKit
#if DUO_RDP
import AVFoundation
import Combine

/// The TV's screen while one is connected.
@MainActor
final class RDPTVDisplay: ObservableObject {
    static let shared = RDPTVDisplay()

    /// A TV (an AirPlay screen or a cable display) is connected.
    @Published private(set) var connected = false
    /// The desktop goes to the TV while one is connected; off, the TV shows the phone's own screen as iOS mirrors it.
    @Published var enabled = true
    /// The TV's size in pixels, for the desktop's Automatic resolution.
    @Published private(set) var pixels: CGSize?

    var active: Bool { connected && enabled }

    private var window: UIWindow?
    private var view: RDPTVView?
    private weak var scene: UIWindowScene?
    private var observers: [NSObjectProtocol] = []

    private init() {
        // The TV's scene may be connected without RDPTVSceneDelegate being called (SwiftUI owns the scene
        // delegates), so it is also picked up here, and looked for whenever a screen comes or goes.
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { n in
            let ws = n.object as? UIWindowScene
            MainActor.assumeIsolated { RDPTVDisplay.shared.adopt(ws) }
        })
        observers.append(nc.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { n in
            let ws = n.object as? UIWindowScene
            MainActor.assumeIsolated { RDPTVDisplay.shared.adopt(ws) }
        })
        observers.append(nc.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: .main) { n in
            let s = n.object as? UIScene
            MainActor.assumeIsolated {
                if let s, s === RDPTVDisplay.shared.scene { RDPTVDisplay.shared.detach() }
            }
        })
        observers.append(nc.addObserver(forName: UIScreen.didConnectNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                RDPTVDisplay.shared.findTV()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                RDPTVDisplay.shared.findTV()
            }
        })
        Task { @MainActor in RDPTVDisplay.shared.findTV() }
    }

    /// Looks among the app's scenes for the TV's, and draws there if one is found.
    func findTV() {
        for s in UIApplication.shared.connectedScenes { adopt(s as? UIWindowScene) }
    }

    func adopt(_ ws: UIWindowScene?) {
        guard let ws, ws.session.role == .windowExternalDisplayNonInteractive, ws !== scene else { return }
        attach(ws)
    }

    /// What iOS has handed the app, for the help when no TV was found.
    var diagnosis: String {
        let roles = UIApplication.shared.connectedScenes.map { s -> String in
            switch s.session.role {
            case .windowApplication: return "app"
            case .windowExternalDisplayNonInteractive: return "tv"
            default: return s.session.role.rawValue
            }
        }
        return "screens \(UIScreen.screens.count), scenes \(roles.joined(separator: "+")), delegate \(RDPTVSceneDelegate.calls)"
    }

    func attach(_ scene: UIWindowScene) {
        guard scene !== self.scene else { return }
        self.scene = scene
        let w = UIWindow(windowScene: scene)
        let v = RDPTVView(frame: scene.coordinateSpace.bounds)
        let vc = UIViewController()
        vc.view = v
        w.rootViewController = vc
        w.isHidden = !enabled
        window = w
        view = v
        let b = scene.coordinateSpace.bounds
        let s = scene.screen.scale
        pixels = CGSize(width: b.width * s, height: b.height * s)
        connected = true
    }

    func detach() {
        scene = nil
        window?.isHidden = true
        window = nil
        view = nil
        pixels = nil
        connected = false
    }

    /// Shows or hides the desktop on the TV; hidden, iOS mirrors the phone's screen there again.
    func setEnabled(_ on: Bool) {
        enabled = on
        window?.isHidden = !on
    }

    func show(_ pb: CVPixelBuffer) {
        guard active else { return }
        view?.show(pb)
    }

    func pointer(x: Int, y: Int) {
        view?.pointer(x: x, y: y)
    }

    /// Back to the waiting picture (the session ended).
    func clear() {
        view?.clear()
    }
}

/// The desktop as large as the TV allows, its shape kept, with the PC's pointer drawn over it.
final class RDPTVView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    private var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    private let arrow = UIImageView()
    private let waiting = UILabel()
    private var canvas = (width: 1920, height: 1080)
    private var pointerAt = (x: 960, y: 540)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        display.videoGravity = .resizeAspect
        let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        arrow.image = UIImage(systemName: "cursorarrow", withConfiguration: cfg)?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        arrow.layer.shadowColor = UIColor.black.cgColor
        arrow.layer.shadowOpacity = 1
        arrow.layer.shadowRadius = 1
        arrow.layer.shadowOffset = .zero
        arrow.sizeToFit()
        arrow.isHidden = true
        addSubview(arrow)
        waiting.text = "SKY RDP\nConnect to a PC on your iPhone"
        waiting.numberOfLines = 2
        waiting.textAlignment = .center
        waiting.textColor = .white.withAlphaComponent(0.7)
        waiting.font = .systemFont(ofSize: 34, weight: .semibold)
        addSubview(waiting)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        waiting.frame = bounds
        placeArrow()
    }

    /// Where the picture sits: aspect fit in the middle.
    private var pictureFrame: CGRect {
        guard canvas.width > 0, canvas.height > 0, bounds.width > 0 else { return .zero }
        let k = min(bounds.width / CGFloat(canvas.width), bounds.height / CGFloat(canvas.height))
        let w = CGFloat(canvas.width) * k, h = CGFloat(canvas.height) * k
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private func placeArrow() {
        let f = pictureFrame
        guard f.width > 0 else { return }
        let k = f.width / CGFloat(canvas.width)
        arrow.frame.origin = CGPoint(x: f.minX + CGFloat(pointerAt.x) * k - 5, y: f.minY + CGFloat(pointerAt.y) * k - 4)
    }

    func pointer(x: Int, y: Int) {
        pointerAt = (x, y)
        placeArrow()
    }

    func show(_ pb: CVPixelBuffer) {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        if canvas.width != w || canvas.height != h { canvas = (w, h); placeArrow() }
        waiting.isHidden = true
        arrow.isHidden = false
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
        if display.sampleBufferRenderer.status == .failed { display.sampleBufferRenderer.flush() }
        display.sampleBufferRenderer.enqueue(sample)
    }

    func clear() {
        display.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        waiting.isHidden = false
        arrow.isHidden = true
    }
}

#endif

/// The TV's scene: iOS hands it over when Screen Mirroring starts and takes it back when it stops. Named in
/// Info.plist, so it exists in every build; only Remote Desktop builds draw on the TV.
@objc(RDPTVSceneDelegate)
final class RDPTVSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    /// How many times iOS connected a TV through this delegate (shown in the TV help, for diagnosis).
    nonisolated(unsafe) static var calls = 0

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        Self.calls += 1
        #if DUO_RDP
        guard let scene = scene as? UIWindowScene else { return }
        MainActor.assumeIsolated { RDPTVDisplay.shared.attach(scene) }
        #endif
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        #if DUO_RDP
        MainActor.assumeIsolated { RDPTVDisplay.shared.detach() }
        #endif
    }
}
