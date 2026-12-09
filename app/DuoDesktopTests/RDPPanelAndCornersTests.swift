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
}
#endif
