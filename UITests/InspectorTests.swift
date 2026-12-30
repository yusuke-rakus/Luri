import XCTest

final class InspectorTests: XCTestCase {
    @MainActor
    func testLaunchIsolatedApp() throws {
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
        XCTAssertTrue(app.windows["editor"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.windows["editor"].staticTexts["LURI"].waitForExistence(timeout: 5))
    }
}
