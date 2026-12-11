import Foundation
import CoreGraphics

/// Geometry shared by drawing and hit testing. Canvas is always the server's actual frame size.
struct RDPViewport {
    var canvas = CGSize(width: 1920, height: 1080)
    var zoom: CGFloat = 1
    var pan = CGPoint.zero
    /// The point of the picture under the fingers when a pinch began, as fractions of its width and height. Kept
    /// for the whole pinch, so that point stays under the fingers: zooming near an edge zooms that edge.
    var pinchFocus: CGPoint?

    func frame(in bounds: CGSize, scale: CGFloat) -> CGRect {
        PictureFit.zoomed(canvasWidth: Int(canvas.width), canvasHeight: Int(canvas.height),
                         in: bounds, screenScale: scale, zoom: zoom, pan: pan).frame
    }

    func point(_ p: CGPoint, in bounds: CGSize, scale: CGFloat, clamp: Bool = false) -> (Int, Int)? {
        DirectTouchEngine.canvasPoint(p, picture: frame(in: bounds, scale: scale),
                                      canvasWidth: Int(canvas.width), canvasHeight: Int(canvas.height), clamp: clamp)
    }

    mutating func constrain(in bounds: CGSize, scale: CGFloat) {
        zoom = min(4, max(1, zoom))
        pan = PictureFit.zoomed(canvasWidth: Int(canvas.width), canvasHeight: Int(canvas.height),
                               in: bounds, screenScale: scale, zoom: zoom, pan: pan).pan
    }

    mutating func magnify(by factor: CGFloat, at anchor: CGPoint, in bounds: CGSize, scale: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        let old = frame(in: bounds, scale: scale)
        guard old.width > 0, old.height > 0 else { return }
        // The focus is set once per pinch: worked out again each step from a frame already stopped at the edges,
        // it would creep to the middle while the zoom is still small.
        let focus = pinchFocus ?? CGPoint(x: min(1, max(0, (anchor.x - old.minX) / old.width)),
                                          y: min(1, max(0, (anchor.y - old.minY) / old.height)))
        pinchFocus = focus
        zoom = min(4, max(1, zoom * factor))
        let fit = PictureFit.frame(canvasWidth: Int(canvas.width), canvasHeight: Int(canvas.height),
                                   in: bounds, screenScale: scale)
        let w = fit.width * zoom, h = fit.height * zoom
        // The pan that puts the focus under the fingers (`PictureFit.zoomed` places the picture at the centre + pan).
        pan = CGPoint(x: anchor.x - focus.x * w - (bounds.width - w) / 2,
                      y: anchor.y - focus.y * h - (bounds.height - h) / 2)
        constrain(in: bounds, scale: scale)
    }
}

enum RDPAutoResolution {
    /// A QHD pixel budget keeps the initial bitmap renderer bounded. Width must be even for RDPEDISP.
    static func pixels(for points: CGSize, scale: CGFloat) -> CGSize? {
        guard points.width.isFinite, points.height.isFinite, scale.isFinite,
              points.width > 0, points.height > 0, scale > 0 else { return nil }
        var w = min(8192, points.width * scale), h = min(8192, points.height * scale)
        // About a 1920 × 1200 picture's worth: the picture is decoded and copied on the processor, and a third more
        // pixels than this made the desktop stutter on the unfolded screen.
        let factor = min(1, min(4096 / max(w, h), sqrt(2_304_000 / (w * h))))
        w = max(200, floor(w * factor / 2) * 2)
        h = max(200, floor(h * factor / 2) * 2)
        return CGSize(width: w, height: h)
    }
}
