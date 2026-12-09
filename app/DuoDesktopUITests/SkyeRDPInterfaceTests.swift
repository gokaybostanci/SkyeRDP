import XCTest

final class SkyeRDPInterfaceTests: XCTestCase {
    func testKeyboardResizesFullScreenTrackpadAndCardOpensSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments = ["--no-app-lock", "--force-open-layout", "--rdp-demo",
                               "--open-computer", "Skysoft Workstation", "--open-way", "screenSharing",
                               "-rdp.directTouch", "NO"]
        app.launch()
        let keyboard = app.buttons["keyboardButton"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 15))
        let pad = app.descendants(matching: .any)["rdpFullScreenTrackpad"].firstMatch
        XCTAssertTrue(pad.waitForExistence(timeout: 5))
        if keyboard.label == "Hide Keyboard" { keyboard.tap() }
        let hidden = NSPredicate(format: "label == %@", "Show Keyboard")
        expectation(for: hidden, evaluatedWith: keyboard)
        waitForExpectations(timeout: 5)
        let expanded = pad.frame
        XCTAssertGreaterThan(expanded.width, app.frame.width * 0.8)
        keyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        let resized = NSPredicate { _, _ in pad.frame.height < expanded.height - 50 }
        expectation(for: resized, evaluatedWith: pad)
        waitForExpectations(timeout: 8)
        XCTAssertLessThanOrEqual(pad.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        attach(app, name: "RDP-keyboard-and-full-trackpad")
        keyboard.tap()
        app.buttons["Back"].firstMatch.tap()
        let edit = app.buttons["Edit Skysoft Workstation"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Last session"].firstMatch.exists)
        attach(app, name: "SkyeRDP-connection-cards")
        edit.tap()
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Skysoft Workstation"].waitForExistence(timeout: 5))
        attach(app, name: "Connection-properties")
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
