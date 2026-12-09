import XCTest

/// App Store pictures. Run only when DUO_STORE_UI is set (the "App Store screenshots" workflow passes it as
/// TEST_RUNNER_DUO_STORE_UI). The PC is the made-up "Skysoft Workstation" of `--rdp-demo`: nothing connects and
/// no real computer is shown. Each test leaves its picture, the whole screen at full resolution, at
/// DUO_STORE_SHOTS/<name>.png and as a kept attachment.
@MainActor
final class AppStoreShotsUITests: XCTestCase {
    private let app = XCUIApplication()
    private let pc = "Skysoft Workstation"
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() async throws {
        continueAfterFailure = false
        guard env["DUO_STORE_UI"] != nil else { throw XCTSkip("DUO_STORE_UI not set") }
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private func openSession(_ orientation: UIDeviceOrientation, directTouch: Bool = false) -> XCUIElement {
        XCUIDevice.shared.orientation = orientation
        app.launchArguments = ["--no-app-lock", "--rdp-demo", "--open-computer", pc, "--open-way", "screenSharing",
                               "-rdp.directTouch", directTouch ? "YES" : "NO", "-rdp.panel.right", "NO"]
        app.launch()
        let keyboard = app.buttons["keyboardButton"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 20), "the floating controls")
        if keyboard.label == "Hide Keyboard" { keyboard.tap() }
        sleep(3)   // the made-up desktop is drawn and the layout settles
        return keyboard
    }

    private func shot(_ name: String) {
        // The open Duo has two screens and XCUIScreen.main can be the dark outside one: keep the larger picture.
        let png = XCUIScreen.screens.map { $0.screenshot() }
            .max { $0.image.size.width * $0.image.size.height < $1.image.size.width * $1.image.size.height }!
            .pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = env["DUO_STORE_SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    /// 1. The full-screen Windows desktop with the floating controls.
    func test1Session() {
        _ = openSession(.landscapeLeft)
        shot("1-session")
    }

    /// 2. Typing: the system keyboard up, the desktop above it.
    func test2Keyboard() {
        let keyboard = openSession(.landscapeLeft)
        keyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "the system keyboard")
        sleep(2)
        shot("2-keyboard")
    }

    /// 3. The controls menu: fit, special keys, clipboard sync, resolution.
    func test3Controls() {
        _ = openSession(.landscapeLeft)
        app.buttons["rdpControls"].tap()
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 5), "the controls menu")
        sleep(1)
        shot("3-controls")
    }

    /// 4. Upright, direct touch.
    func test4Upright() {
        _ = openSession(.portrait, directTouch: true)
        shot("4-upright")
    }

    /// 5. The list of computers, with the last session's picture on its card.
    func test5List() {
        _ = openSession(.portrait)
        app.buttons["rdpControls"].tap()
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(app.buttons["Edit \(pc)"].waitForExistence(timeout: 8), "the computer's card")
        sleep(2)
        shot("5-list")
    }
}
