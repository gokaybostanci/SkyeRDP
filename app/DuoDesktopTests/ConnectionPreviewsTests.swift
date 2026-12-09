import XCTest
import UIKit
@testable import DuoDesktop

@MainActor
final class ConnectionPreviewsTests: XCTestCase {
    func testPreviewSurvivesReloadAndRemovalDoesNotDeleteAnotherComputer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let previews = ConnectionPreviews(directory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 18)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
        }
        previews.save(image, for: "../first-pc")
        previews.save(image, for: "second-pc")
        let restored = ConnectionPreviews(directory: directory)
        XCTAssertNotNil(restored.image(for: "../first-pc"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
        restored.remove("../first-pc")
        XCTAssertNil(restored.image(for: "../first-pc"))
        XCTAssertNotNil(restored.image(for: "second-pc"))
        XCTAssertNil(ConnectionPreviews(directory: directory).image(for: "../first-pc"))
    }
}
