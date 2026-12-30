import CoreGraphics
import XCTest

final class InspectorTests: XCTestCase {
    @MainActor
    func testMixer() throws {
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
        XCTAssertTrue(window.staticTexts["基本補正"].exists)
        XCTAssertTrue(window.staticTexts["色調・トーン"].exists)
        window.disclosureTriangles["カラーミキサー"].click()
        let saturation = window.radioButtons["彩度"]
        XCTAssertTrue(saturation.waitForExistence(timeout: 5))
        saturation.click()
        let red = window.sliders["レッド・彩度"]
        XCTAssertTrue(red.waitForExistence(timeout: 5))
        // The custom mixer track exposes a value but no AXOrientation for adjust(toNormalizedSliderPosition:).
        red.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).click()
        let adjustedSaturation = red.normalizedSliderPosition
        XCTAssertGreaterThan(adjustedSaturation, 0.5)
        window.radioButtons["輝度"].click()
        let lightness = window.sliders["レッド・輝度"]
        XCTAssertEqual(lightness.normalizedSliderPosition, 0.5, accuracy: 0.01)
        lightness.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).click()
        let adjustedLightness = lightness.normalizedSliderPosition
        XCTAssertLessThan(adjustedLightness, 0.5)
        window.radioButtons["色相"].click()
        XCTAssertEqual(window.sliders["レッド・色相"].normalizedSliderPosition, 0.5, accuracy: 0.01)
        window.radioButtons["彩度"].click()
        XCTAssertEqual(red.normalizedSliderPosition, adjustedSaturation)
        XCTAssertEqual(window.sliders["オレンジ・彩度"].normalizedSliderPosition, 0.5, accuracy: 0.01)
        window.radioButtons["輝度"].click()
        XCTAssertEqual(lightness.normalizedSliderPosition, adjustedLightness)

    }
}
