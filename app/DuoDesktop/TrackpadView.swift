import SwiftUI
import UIKit

/// The trackpad panel: raw touches turned into `TrackpadEngine` calls. One finger moves; a tap clicks; two
/// fingers tapping right-click; two fingers moving scroll (with a short glide after lift); a tap then touch and
/// hold, then move, drags. No drawn buttons: the whole pad clicks.
final class TrackpadUIView: UIView, UIGestureRecognizerDelegate {
    var engine: TrackpadEngine?
    var ignoresIndirectPointer = false
    var onMouseHover: ((Bool) -> Void)?
    @objc private func mouseHovered(_ gesture: UIHoverGestureRecognizer) {
        onMouseHover?(gesture.state == .began || gesture.state == .changed)
    }
    /// Two fingers spreading or closing zoom (the factor since the last call, and the fingers' centre). Two fingers
    /// moving together still scroll: the first ~10 pt of movement decide which it is (`TwoFingerIntent`), and once
    /// a scroll is under way the pinch recognizer may not begin, so a scroll is never taken over by a zoom.
    var onPinch: ((CGFloat, CGPoint) -> Void)? {
        didSet { pinch.isEnabled = onPinch != nil }
    }
    private lazy var pinch: UIPinchGestureRecognizer = {
        let gesture = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        gesture.isEnabled = false
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        gesture.delegate = self
        return gesture
    }()
    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { intent = .pinch; engine?.releaseAll(); cancelGlideAndTouches(); onPinchBegan?() }
        if gesture.state == .began || gesture.state == .changed {
            onPinch?(gesture.scale, gesture.location(in: self))
            gesture.scale = 1
        }
    }
    var onPinchBegan: (() -> Void)?
    private var intent = TwoFingerIntent.undecided
    private var startSpread: CGFloat = 0
    private var twoTravel: CGFloat = 0
    private var heldScroll = CGPoint.zero

    /// How far apart the fingers are: twice their mean distance from their centre.
    private func spread(_ set: Set<UITouch>) -> CGFloat {
        let c = centroid(set)
        guard set.count > 1 else { return 0 }
        let total = set.reduce(CGFloat(0)) { sum, t in
            let p = t.location(in: self)
            return sum + hypot(p.x - c.x, p.y - c.y)
        }
        return 2 * total / CGFloat(set.count)
    }

    var longPressRightClick = false {
        didSet { rightPress.isEnabled = longPressRightClick }
    }
    private lazy var rightPress: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(rightPressed(_:)))
        gesture.minimumPressDuration = 0.55
        gesture.allowableMovement = 8
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        gesture.delegate = self
        gesture.isEnabled = false
        return gesture
    }()

    @objc private func rightPressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        engine?.tap(button: 1, at: gesture.location(in: self), time: CACurrentMediaTime())
        KeyFeedback.tap()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // A two-finger scroll already under way is never turned into a zoom.
        if gestureRecognizer === pinch { return intent != .scroll }
        guard gestureRecognizer === rightPress else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        return !pendingDrag && engine?.dragging != true && engine?.scrollHeld != true
    }
    private static let tapMaxDuration: TimeInterval = 0.3
    private static let tapMaxTravel: CGFloat = 8

    private var touches: Set<UITouch> = []
    private var startTime: TimeInterval = 0
    private var startPoint = CGPoint.zero
    private var travel: CGFloat = 0
    private var maxTouches = 0
    private var pendingDrag = false
    private var lastCentroid = CGPoint.zero
    private var lastTime: TimeInterval = 0
    private var scrollVelocity = CGPoint.zero // pt per second
    private var glide: CADisplayLink?
    /// This touch scrolled with one finger while the Scroll button was held (it glides on a quick lift, as two do).
    private var buttonScrolled = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        // The surface is drawn by SwiftUI as Liquid Glass (`TrackpadView.surface`); this view only takes touches.
        backgroundColor = .clear
        addGestureRecognizer(rightPress)
        addGestureRecognizer(pinch)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(mouseHovered(_:))))
        isAccessibilityElement = true
        accessibilityLabel = "Trackpad"
        accessibilityHint = "Move one finger to move the pointer. Tap to click."
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func centroid(_ set: Set<UITouch>) -> CGPoint {
        guard !set.isEmpty else { return .zero }
        var sx: CGFloat = 0, sy: CGFloat = 0
        for t in set {
            let p = t.location(in: self)
            sx += p.x
            sy += p.y
        }
        return CGPoint(x: sx / CGFloat(set.count), y: sy / CGFloat(set.count))
    }

    override func touchesBegan(_ new: Set<UITouch>, with event: UIEvent?) {
        let new = ignoresIndirectPointer ? new.filter { $0.type != .indirectPointer } : new
        guard !new.isEmpty else { return }
        stopGlide()
        let now = event?.timestamp ?? CACurrentMediaTime()
        if touches.isEmpty {
            engine?.onFingerDown?(true)
            startTime = now
            startPoint = centroid(new)
            travel = 0
            maxTouches = 0
            pendingDrag = engine?.touchStartsDrag(at: now) ?? false
            engine?.resetScroll()
            scrollVelocity = .zero
            buttonScrolled = false
            intent = .undecided
        }
        touches.formUnion(new)
        maxTouches = max(maxTouches, touches.count)
        if touches.count > 1 { pendingDrag = false }
        if touches.count >= 2, intent == .undecided {
            startSpread = spread(touches)
            twoTravel = 0
            heldScroll = .zero
        }
        lastCentroid = centroid(touches)
        lastTime = now
    }

    override func touchesMoved(_ moved: Set<UITouch>, with event: UIEvent?) {
        guard !touches.isEmpty else { return }
        guard let engine else { return }
        let now = event?.timestamp ?? CACurrentMediaTime()
        let c = centroid(touches)
        let dx = c.x - lastCentroid.x, dy = c.y - lastCentroid.y
        let dt = max(0.001, now - lastTime)
        lastCentroid = c
        lastTime = now
        travel += hypot(dx, dy)
        if maxTouches >= 2 {
            guard touches.count >= 2 else { return }
            if onPinch != nil, intent != .scroll {
                // Spreading or closing is the pinch recognizer's (it zooms); this only holds the scroll back until
                // the fingers have shown which it is.
                guard intent == .undecided else { return }
                twoTravel += hypot(dx, dy)
                heldScroll.x += dx; heldScroll.y += dy
                intent = TwoFingerIntent.decide(spreadChange: spread(touches) - startSpread, travel: twoTravel)
                guard intent == .scroll else { return }
                // The movement held back while deciding is sent now, so nothing is lost.
                engine.scroll(dx: heldScroll.x, dy: heldScroll.y)
                heldScroll = .zero
                scrollVelocity = CGPoint(x: dx / dt, y: dy / dt)
                return
            }
            engine.scroll(dx: dx, dy: dy)
            scrollVelocity = CGPoint(x: dx / dt, y: dy / dt)
        } else if engine.scrollHeld {
            // The Scroll button is held: the one finger scrolls, through the same path as two fingers.
            pendingDrag = false
            buttonScrolled = true
            engine.move(dx: dx, dy: dy, dt: dt)
            scrollVelocity = CGPoint(x: dx / dt, y: dy / dt)
        } else {
            if pendingDrag, !engine.dragging, travel > 2 {
                pendingDrag = false
                engine.beginDrag()
            }
            engine.move(dx: dx, dy: dy, dt: dt)
        }
    }

    override func touchesEnded(_ ended: Set<UITouch>, with event: UIEvent?) {
        finish(ended, event: event, cancelled: false)
    }

    override func touchesCancelled(_ ended: Set<UITouch>, with event: UIEvent?) {
        finish(ended, event: event, cancelled: true)
    }

    private func finish(_ ended: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
        guard !touches.isDisjoint(with: ended) else { return }
        touches.subtract(ended)
        lastCentroid = centroid(touches)
        guard touches.isEmpty, let engine else { return }
        engine.onFingerDown?(false)
        let now = event?.timestamp ?? CACurrentMediaTime()
        let isTap = !cancelled && now - startTime <= Self.tapMaxDuration && travel <= Self.tapMaxTravel
        if engine.dragging {
            engine.endDrag()
        } else if isTap {
            KeyFeedback.tap()
            engine.tap(button: maxTouches >= 2 ? 1 : 0, at: startPoint, time: now)
        } else if maxTouches >= 2 || (buttonScrolled && engine.scrollHeld), !cancelled, hypot(scrollVelocity.x, scrollVelocity.y) > 60,
                  now - lastTime < 0.08 {
            startGlide()
        }
        pendingDrag = false
    }

    // MARK: Glide after a two-finger scroll

    private func startGlide() {
        let link = CADisplayLink(target: self, selector: #selector(glideTick(_:)))
        link.add(to: .main, forMode: .common)
        glide = link
    }

    @objc private func glideTick(_ link: CADisplayLink) {
        let dt = max(0.001, link.targetTimestamp - link.timestamp)
        scrollVelocity.x *= 0.93
        scrollVelocity.y *= 0.93
        guard hypot(scrollVelocity.x, scrollVelocity.y) > 20 else { return stopGlide() }
        engine?.scroll(dx: scrollVelocity.x * dt, dy: scrollVelocity.y * dt)
    }

    fileprivate func stopGlide() {
        glide?.invalidate()
        glide = nil
    }

    /// Stops the glide, and makes a finger still down count as neither a tap nor a drag when it lifts.
    func cancelGlideAndTouches() {
        stopGlide()
        pendingDrag = false
        scrollVelocity = .zero
        travel = .infinity // a finger still down then lifting is not a tap
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil { engine?.releaseAll() }
        super.willMove(toWindow: newWindow)
    }
}

/// What two fingers on the trackpad are doing: scrolling (moving together) or zooming (spreading or closing).
enum TwoFingerIntent: Equatable {
    case undecided, scroll, pinch

    /// Movement of the fingers' centre that settles a scroll, and change of their spread that settles a zoom.
    static let scrollTravel: CGFloat = 10
    static let pinchSpread: CGFloat = 28

    static func decide(spreadChange: CGFloat, travel: CGFloat) -> TwoFingerIntent {
        let change = abs(spreadChange)
        if change >= pinchSpread, change > travel { return .pinch }
        if travel >= scrollTravel, travel >= change { return .scroll }
        return .undecided
    }
}

struct TrackpadView: UIViewRepresentable {
    let engine: TrackpadEngine
    var longPressRightClick = false
    var ignoresIndirectPointer = false
    var onMouseHover: ((Bool) -> Void)? = nil
    var onPinchBegan: (() -> Void)? = nil
    var onPinch: ((CGFloat, CGPoint) -> Void)? = nil

    /// The trackpad's surface: one large flat key, the keys' fill and corner, like the system keyboard's space bar.
    static let cornerRadius: CGFloat = KeyLook.cornerRadius

    func makeUIView(context: Context) -> TrackpadUIView {
        let v = TrackpadUIView()
        v.attach(engine)
        v.longPressRightClick = longPressRightClick
        v.ignoresIndirectPointer = ignoresIndirectPointer
        v.onPinch = onPinch
        v.onPinchBegan = onPinchBegan
        v.onMouseHover = onMouseHover
        return v
    }

    func updateUIView(_ v: TrackpadUIView, context: Context) {
        v.engine = engine
        v.longPressRightClick = longPressRightClick
        v.ignoresIndirectPointer = ignoresIndirectPointer
        v.onPinch = onPinch
        v.onPinchBegan = onPinchBegan
        v.onMouseHover = onMouseHover
    }
}

extension TrackpadUIView {
    /// Connects the engine's release to this view's glide.
    func attach(_ engine: TrackpadEngine) {
        self.engine = engine
        engine.onReleaseAll = { [weak self] in self?.cancelGlideAndTouches() }
        engine.onScrollReleased = { [weak self] in self?.stopGlide() }
    }
}
