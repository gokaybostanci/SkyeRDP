import XCTest
@testable import DuoDesktop

final class RDPViewportTests: XCTestCase {
    func testLetterboxDoesNotClickDesktop() {
        let v = RDPViewport()
        let bounds = CGSize(width: 400, height: 400)
        XCTAssertNil(v.point(CGPoint(x: 200, y: 20), in: bounds, scale: 3))
        let frame = v.frame(in: bounds, scale: 3)
        let centre = v.point(CGPoint(x: frame.midX, y: frame.midY), in: bounds, scale: 3)
        XCTAssertEqual(centre?.0, 960)
        XCTAssertEqual(centre?.1, 540)
    }

    func testZoomAndPanHitTestMatchesRenderedPixel() throws {
        var v = RDPViewport(canvas: CGSize(width: 2560, height: 1440), zoom: 2.4,
                            pan: CGPoint(x: 83, y: -27))
        for bounds in [CGSize(width: 400, height: 600), CGSize(width: 800, height: 320)] {
            v.constrain(in: bounds, scale: 3)
            let frame = v.frame(in: bounds, scale: 3)
            let point = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
            let pixel = try XCTUnwrap(v.point(point, in: bounds, scale: 3))
            let rendered = CGPoint(x: frame.minX + CGFloat(pixel.0) / v.canvas.width * frame.width,
                                   y: frame.minY + CGFloat(pixel.1) / v.canvas.height * frame.height)
            XCTAssertLessThanOrEqual(abs(rendered.x - point.x), frame.width / v.canvas.width + 0.01)
            XCTAssertLessThanOrEqual(abs(rendered.y - point.y), frame.height / v.canvas.height + 0.01)
        }
    }

    func testDragOutsidePictureClampsButTapDoesNot() {
        let v = RDPViewport()
        let bounds = CGSize(width: 400, height: 225)
        XCTAssertNil(v.point(CGPoint(x: 500, y: 500), in: bounds, scale: 2))
        let p = v.point(CGPoint(x: 500, y: 500), in: bounds, scale: 2, clamp: true)
        XCTAssertEqual(p?.0, 1919)
        XCTAssertEqual(p?.1, 1079)
    }

    func testAutoResolutionIsBoundedAndRotates() throws {
        let portrait = try XCTUnwrap(RDPAutoResolution.pixels(for: CGSize(width: 800, height: 1000), scale: 3))
        let landscape = try XCTUnwrap(RDPAutoResolution.pixels(for: CGSize(width: 1000, height: 800), scale: 3))
        XCTAssertEqual(portrait.width, landscape.height)
        XCTAssertEqual(portrait.height, landscape.width)
        for size in [portrait, landscape] {
            XCTAssertLessThanOrEqual(size.width * size.height, 3_686_400)
            XCTAssertEqual(Int(size.width) % 2, 0)
            XCTAssertGreaterThanOrEqual(size.width, 200)
        }
        XCTAssertNil(RDPAutoResolution.pixels(for: .zero, scale: 3))
        XCTAssertNil(RDPAutoResolution.pixels(for: CGSize(width: CGFloat.infinity, height: 400), scale: 3))
    }

    func testAutomaticSettingRoundTripsAndHasSafeInitialSize() throws {
        let data = try JSONEncoder().encode(RDPScreen.Size.automatic)
        XCTAssertEqual(try JSONDecoder().decode(RDPScreen.Size.self, from: data), .automatic)
        var screen = RDPScreen(size: .automatic)
        XCTAssertEqual(screen.width, 1920)
        screen.resolvedPixels = CGSize(width: 1200, height: 1600)
        XCTAssertEqual(screen.width, 1200)
        XCTAssertEqual(screen.height, 1600)
        XCTAssertEqual(screen.desktopScale, 200)
    }
}

#if DUO_RDP
@MainActor
final class RDPDirectControlTests: XCTestCase {
    func testKeyboardSizedViewportFitsDesktopAndKeepsClickMapping() throws {
        let picture = RDPPictureView()
        picture.frame = CGRect(x: 0, y: 0, width: 900, height: 650)
        picture.layoutIfNeeded()
        let originalHeight = picture.displayedFrame.height
        picture.frame.size.height = 250
        picture.resetViewport()
        let displayed = picture.displayedFrame
        XCTAssertLessThan(displayed.height, originalHeight)
        XCTAssertGreaterThanOrEqual(displayed.minY, 0)
        XCTAssertLessThanOrEqual(displayed.maxY, 250)
        let point = try XCTUnwrap(picture.remotePoint(CGPoint(x: displayed.midX, y: displayed.midY)))
        XCTAssertEqual(point.0, 960)
        XCTAssertEqual(point.1, 540)
    }

    private final class Recorder: RDPOutput {
        var events: [RDPEvent] = []
        func send(_ event: RDPEvent) { events.append(event) }
    }

    func testServerResizeReleasesDragAndUpdatesBothInputEngines() {
        let c = RDPControls(screen: RDPScreen())
        let rec = Recorder()
        c.input.isOpen = { true }
        c.input.output = rec
        c.parts.touch.beginDrag(at: (900, 500), now: (1000, 600))
        c.resize(width: 1200, height: 1600)
        XCTAssertFalse(c.parts.touch.dragging)
        XCTAssertEqual(c.input.canvas.width, 1200)
        XCTAssertEqual(c.parts.touch.canvasHeight, 1600)
        XCTAssertEqual(c.parts.trackpad.canvasHeight, 1600)
        XCTAssertEqual(rec.events.last, .mouse(flags: RDPFlags.left, x: 1000, y: 600))
        rec.events = []
        c.parts.touch.click(at: (1199, 1599), button: 0, time: 1)
        XCTAssertEqual(rec.events.last, .mouse(flags: RDPFlags.left, x: 1199, y: 1599))
        XCTAssertEqual(c.parts.trackpad.pixel.0, 1199)
        XCTAssertEqual(c.parts.trackpad.pixel.1, 1599)
    }

    func testCancelledHoldDoesNotRightClick() {
        let c = RDPControls(screen: RDPScreen())
        let rec = Recorder()
        c.input.isOpen = { true }
        c.input.output = rec
        c.parts.touch.holdBegan(at: (300, 200))
        c.parts.touch.holdCancelled()
        c.parts.touch.holdEnded(at: (300, 200), time: 1)
        XCTAssertTrue(rec.events.isEmpty)
    }
}
#endif
