#if DUO_RDP
import UIKit
import XCTest
@testable import DuoDesktop

@MainActor
final class RDPPanelAndCornersTests: XCTestCase {
    func testFoldedPanelShowsOnlyPinnedInPanelOrder() {
        let pinned = RDPPanelItem.pinned("more,keyboard,unknown")
        XCTAssertEqual(RDPPanelItem.shown(open: false, pinned: pinned), [.keyboard, .more])
        XCTAssertEqual(RDPPanelItem.shown(open: true, pinned: pinned), RDPPanelItem.allCases)
        XCTAssertEqual(RDPPanelItem.raw(pinned), "keyboard,more")
        XCTAssertEqual(RDPPanelItem.pinned(RDPPanelItem.defaultPinned), [.keyboard, .more])
    }

    func testCornerClearanceSquareDisplayNeedsNothing() {
        let e = RDPCornerClearance.insets(safe: .zero, keyboardUp: false)
        XCTAssertEqual([e.top, e.leading, e.bottom, e.trailing], [0, 0, 0, 0])
    }

    func testCornerClearanceKeepsCameraSideAndCorners() {
        let c = RDPCornerClearance.corner(radius: RDPCornerClearance.radius)
        XCTAssertEqual(c, 17)
        // Sideways: the camera side keeps its whole inset; top and bottom only the corner.
        let side = RDPCornerClearance.insets(safe: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), keyboardUp: false)
        XCTAssertEqual([side.top, side.leading, side.bottom, side.trailing], [c, 62, c, 62])
        // Keyboard up: nothing at the bottom.
        let up = RDPCornerClearance.insets(safe: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0), keyboardUp: true)
        XCTAssertEqual([up.top, up.leading, up.bottom, up.trailing], [59, c, 0, c])
    }

    func testTwoFingersMovingTogetherScrollAndSpreadingZooms() {
        // Moving together (little spread change): a scroll once they have moved 10 pt.
        XCTAssertEqual(TwoFingerIntent.decide(spreadChange: 3, travel: 6), .undecided)
        XCTAssertEqual(TwoFingerIntent.decide(spreadChange: 4, travel: 12), .scroll)
        // A long scroll with the fingers drifting apart stays a scroll (decided early, never changed).
        XCTAssertEqual(TwoFingerIntent.decide(spreadChange: 20, travel: 40), .scroll)
        // Spreading with the centre still: a zoom.
        XCTAssertEqual(TwoFingerIntent.decide(spreadChange: 30, travel: 4), .pinch)
        XCTAssertEqual(TwoFingerIntent.decide(spreadChange: -30, travel: 4), .pinch)
    }

    func testScaleOnlyChangeNudgesTheSizeFirst() {
        let size = CGSize(width: 2556, height: 1178)
        XCTAssertEqual(RDPResizePlan.steps(for: size, scaleOnly: false), [size])
        XCTAssertEqual(RDPResizePlan.steps(for: size, scaleOnly: true), [CGSize(width: 2554, height: 1178), size])
        let small = CGSize(width: 200, height: 400)
        XCTAssertEqual(RDPResizePlan.steps(for: small, scaleOnly: true), [CGSize(width: 202, height: 400), small])
    }

    func testPinchNearAnEdgeZoomsThatEdge() {
        var v = RDPViewport()
        v.canvas = CGSize(width: 1920, height: 1080)
        let bounds = CGSize(width: 960, height: 540)   // the picture fits exactly: no room to pan at 1x
        let anchor = CGPoint(x: 900, y: 500)           // near the bottom-right corner
        for _ in 0..<12 { v.magnify(by: 1.08, at: anchor, in: bounds, scale: 1) }
        XCTAssertGreaterThan(v.zoom, 2)
        // The desktop point first under the fingers (1800, 1000) is still there, not pulled to the middle.
        let p = v.point(anchor, in: bounds, scale: 1)
        XCTAssertEqual(Double(p?.0 ?? 0), 1800, accuracy: 6)
        XCTAssertEqual(Double(p?.1 ?? 0), 1000, accuracy: 6)
        // A new pinch starts from where its own fingers are.
        v.pinchFocus = nil
        v.magnify(by: 1.05, at: CGPoint(x: 100, y: 100), in: bounds, scale: 1)
        XCTAssertNotNil(v.pinchFocus)
    }

    func testKeySequencesSaveAndLabel() {
        // Nothing saved yet: the Tab then Enter starter.
        let starter = KeySequences.load("")
        XCTAssertEqual(starter.first?.steps.map(\.key), ["tab", "return"])
        XCTAssertEqual(starter.first?.steps.map(\.label), ["Tab", "Enter"])
        let copy = KeySequence(name: "", steps: [KeyStep(key: "c", ctrl: true), KeyStep(key: "escape", ctrl: true, shift: true)])
        XCTAssertEqual(copy.title, "Ctrl+C › Ctrl+Shift+Esc")
        let back = KeySequences.load(KeySequences.save([copy]))
        XCTAssertEqual(back, [copy])
        // Everything deleted stays deleted (an empty list is not the starter again).
        XCTAssertEqual(KeySequences.load(KeySequences.save([])), [])
        for step in copy.steps { XCTAssertNotNil(KeySequences.key(step.key)) }
    }
}
#endif
