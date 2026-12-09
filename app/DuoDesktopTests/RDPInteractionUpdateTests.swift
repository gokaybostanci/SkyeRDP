import XCTest
import UIKit
@testable import DuoDesktop


@MainActor
final class RDPInteractionUpdateTests: XCTestCase {
    func testClipboardUnicodeAndWindowsLineEndings() throws {
        let text = "Türkçe: ığüşöç İĞÜŞÖÇ 😀\nSecond line"
        let encoded = try XCTUnwrap(RDPClipboardText.encode(text))
        XCTAssertEqual(RDPClipboardText.decode(encoded), text)
        XCTAssertNil(RDPClipboardText.decode(Data([0x41, 0]))) // no terminator
        XCTAssertNil(RDPClipboardText.decode(Data([0x41, 0, 0])))
        XCTAssertNil(RDPClipboardText.encode("a\0b"))
        XCTAssertNil(RDPClipboardText.encode(String(repeating: "x", count: RDPClipboardText.maximumBytes)))
    }

    func testRemoteClipboardDoesNotEchoBack() {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let bridge = RDPPhoneClipboard(board: board)
        bridge.receive("From Windows: ğüş")
        XCTAssertEqual(board.string, "From Windows: ğüş")
        XCTAssertNil(bridge.changedText(automatic: true))
        board.string = "From iPhone"
        XCTAssertEqual(bridge.changedText(automatic: true), "From iPhone")
        XCTAssertNil(bridge.changedText(automatic: true))
    }

    #if DUO_RDP
    func testRealClipboardChannelHandlersRoundTripAndRejectStaleData() {
        XCTAssertEqual(duo_clipboard_protocol_checks(), 0, "Protocol failure bitmask")
    }
    #endif

    func testPinchAnchorsDesktopPixelWithoutMovingPointer() throws {
        var viewport = RDPViewport()
        let size = CGSize(width: 900, height: 600)
        let anchor = CGPoint(x: 450, y: 300)
        let before = try XCTUnwrap(viewport.point(anchor, in: size, scale: 3))
        viewport.magnify(by: 2, at: anchor, in: size, scale: 3)
        XCTAssertEqual(viewport.zoom, 2)
        let after = try XCTUnwrap(viewport.point(anchor, in: size, scale: 3))
        XCTAssertEqual(before.0, after.0)
        XCTAssertEqual(before.1, after.1)
    }

    func testFloatingPanelStaysWithinSmallKeyboardViewport() {
        let size = CGSize(width: 800, height: 160)
        let panel = CGSize(width: 260, height: 56)
        for right in [false, true] {
            for fraction in [-1.0, 0, 0.5, 1, 2] {
                let point = RDPPanelPlacement.centre(in: size, panel: panel, right: right, fraction: fraction)
                XCTAssertGreaterThanOrEqual(point.x - panel.width / 2, 0)
                XCTAssertLessThanOrEqual(point.x + panel.width / 2, size.width)
                XCTAssertGreaterThanOrEqual(point.y - panel.height / 2, 0)
                XCTAssertLessThanOrEqual(point.y + panel.height / 2, size.height)
            }
        }
    }

    private final class Recorder: RDPOutput {
        var events: [RDPEvent] = []
        func send(_ event: RDPEvent) { events.append(event) }
    }
    func testPhysicalRightButtonWheelAndFocusRelease() {
        let input = RDPInput()
        input.isOpen = { true }
        let recorder = Recorder()
        input.output = recorder
        let parts = SessionParts(sink: input)
        parts.setCanvas(width: 1920, height: 1080, fullWidth: 1920)
        parts.trackpad.adopt(x: 500, y: 300)
        let mouse = RDPNativeMouse()
        mouse.engine = parts.trackpad; mouse.enabled = true; mouse.overDesktop = true
        mouse.button(1, down: true)
        XCTAssertTrue(recorder.events.contains(.mouse(flags: RDPFlags.right | RDPFlags.down, x: 500, y: 300)))
        mouse.enabled = false
        XCTAssertEqual(recorder.events.last, .mouse(flags: RDPFlags.right, x: 500, y: 300))
        recorder.events.removeAll()
        mouse.wheel(x: 0, y: 1)
        XCTAssertTrue(recorder.events.isEmpty)
        mouse.enabled = true
        mouse.wheel(x: 0, y: 1)
        XCTAssertTrue(recorder.events.contains { if case let .mouse(flags, _, _) = $0 { return flags & RDPFlags.wheel != 0 }; return false })
        mouse.button(2, down: true)
        XCTAssertTrue(recorder.events.contains(.mouse(flags: 0x4000 | RDPFlags.down, x: 500, y: 300)))
        mouse.overDesktop = false
        XCTAssertEqual(recorder.events.last, .mouse(flags: 0x4000, x: 500, y: 300))
    }
}
