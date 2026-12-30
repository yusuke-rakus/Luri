import CoreGraphics
import XCTest

final class InspectorTests: XCTestCase {
    @MainActor
    func testLayerAmount() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        guard identifier.hasPrefix("com.yusukematsumoto.luri.uitest.") else {
            return XCTFail("UIテスト専用のアプリを指定してください")
        }
        let app = XCUIApplication(url: url)
        app.open(directory.appending(path: "sample.jpg"))
        addTeardownBlock { @MainActor in app.terminate() }
        let window = app.windows["editor"]
        XCTAssertTrue(window.staticTexts["LURI"].waitForExistence(timeout: 5))
        let amount = window.sliders["適用量"]
        XCTAssertTrue(amount.waitForExistence(timeout: 15))

        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).click()
        XCTAssertTrue((0.5...0.7).contains(amount.normalizedSliderPosition))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(amount.normalizedSliderPosition, 1, accuracy: 0.01)
    }
}
