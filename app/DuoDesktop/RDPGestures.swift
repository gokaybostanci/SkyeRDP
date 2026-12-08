#if DUO_RDP
import UIKit

/// Mouse emulation, not RDP multitouch. One finger scrolls; hold then move drags.
/// Two fingers zoom/pan the local picture without sending gestures to Windows.
@MainActor
final class RDPGestures: NSObject, UIGestureRecognizerDelegate {
    weak var picture: RDPPictureView?
    var engine: DirectTouchEngine?
    var direct = false { didSet { cancel() } }
    var enabled = false { didSet { if !enabled { cancel() } } }
    private var recognizers: [UIGestureRecognizer] = []
    private var holdStart = CGPoint.zero
    private var scrolling = false
    private var lastZoom: CGFloat = 1

    init(picture: RDPPictureView) {
        self.picture = picture
        super.init()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.45
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        scroll.maximumNumberOfTouches = 1
        scroll.require(toFail: hold)
        tap.require(toFail: hold)
        tap.require(toFail: scroll)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        recognizers = [tap, hold, scroll, pan, pinch]
        for r in recognizers { r.delegate = self; picture.addGestureRecognizer(r) }
        picture.isMultipleTouchEnabled = true
    }

    func cancel() {
        engine?.releaseAll()
        scrolling = false
        for r in recognizers { r.isEnabled = false; r.isEnabled = true }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard enabled, let picture else { return false }
        if recognizer is UIPinchGestureRecognizer { return true }
        if let pan = recognizer as? UIPanGestureRecognizer, pan.minimumNumberOfTouches == 2 { return true }
        return direct && picture.remotePoint(recognizer.location(in: picture)) != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let pair = [gestureRecognizer, other]
        return pair.contains { $0 is UIPinchGestureRecognizer } && pair.contains {
            ($0 as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
        }
    }

    @objc private func tapped(_ r: UITapGestureRecognizer) {
        guard enabled, direct, let p = picture, let point = p.remotePoint(r.location(in: p)) else { return }
        engine?.click(at: point, button: 0, time: CACurrentMediaTime())
    }

    @objc private func held(_ r: UILongPressGestureRecognizer) {
        guard let p = picture else { return }
        let location = r.location(in: p)
        switch r.state {
        case .began:
            guard enabled, direct, let point = p.remotePoint(location) else { return }
            holdStart = location
            engine?.holdBegan(at: point)
        case .changed:
            if hypot(location.x - holdStart.x, location.y - holdStart.y) > 6,
               let point = p.remotePoint(location, clamp: true) { engine?.holdMoved(to: point) }
        case .ended:
            engine?.holdEnded(at: p.remotePoint(location, clamp: true), time: CACurrentMediaTime())
        case .cancelled, .failed: engine?.holdCancelled()
        default: break
        }
    }

    @objc private func scrolled(_ r: UIPanGestureRecognizer) {
        guard let p = picture else { return }
        if r.state == .began, let point = p.remotePoint(r.location(in: p)) {
            scrolling = true
            engine?.beginScroll(at: point)
        }
        if r.state == .changed, scrolling {
            let d = r.translation(in: p)
            engine?.scroll(dx: d.x, dy: d.y)
        }
        r.setTranslation(.zero, in: p)
        if r.state == .ended || r.state == .cancelled || r.state == .failed {
            scrolling = false
            engine?.resetScroll()
        }
    }

    @objc private func panned(_ r: UIPanGestureRecognizer) {
        guard let p = picture else { return }
        if r.state == .began { p.beginManualViewport() }
        let d = r.translation(in: p)
        p.viewport.pan.x += d.x
        p.viewport.pan.y += d.y
        r.setTranslation(.zero, in: p)
        p.updateViewport()
    }

    @objc private func pinched(_ r: UIPinchGestureRecognizer) {
        guard let p = picture else { return }
        if r.state == .began { p.beginManualViewport(); lastZoom = r.scale }
        let old = p.displayedFrame
        let anchor = r.location(in: p)
        p.viewport.zoom = min(4, max(1, p.viewport.zoom * r.scale / max(0.01, lastZoom)))
        lastZoom = r.scale
        // Keep the desktop pixel under the fingers fixed while zooming.
        let new = p.viewport.frame(in: p.bounds.size, scale: p.screenScale)
        if old.width > 0, old.height > 0 {
            p.viewport.pan.x += anchor.x - (new.minX + (anchor.x - old.minX) / old.width * new.width)
            p.viewport.pan.y += anchor.y - (new.minY + (anchor.y - old.minY) / old.height * new.height)
        }
        p.updateViewport()
    }
}
#endif
