import CoreGraphics
import XCTest

final class InspectorTests: XCTestCase {
    @MainActor
    func testMixerAndLayerAmount() throws {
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
        let amount = window.sliders["適用量"]
        XCTAssertTrue(amount.waitForExistence(timeout: 15))

        amount.adjust(toNormalizedSliderPosition: 0.6)
        XCTAssertTrue((0.5...0.7).contains(amount.normalizedSliderPosition))
        capture(window, "Layer")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(amount.normalizedSliderPosition, 1, accuracy: 0.01)

        window.disclosureTriangles["カラーミキサー"].click()
        let saturation = window.radioButtons["彩度"]
        XCTAssertTrue(saturation.waitForExistence(timeout: 5))
        saturation.click()
        let red = window.sliders["レッド・彩度"]
        XCTAssertTrue(red.waitForExistence(timeout: 5))
        // The custom mixer track exposes a value but no AXOrientation for adjust(toNormalizedSliderPosition:).
        red.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).click()
        let redValue = window.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "レッド・彩度 ")).firstMatch
        XCTAssertEqual(redValue.value as? String, "編集済み")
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
        capture(window, "Mixer")
        window.radioButtons["色相"].click()
        let category = window.disclosureTriangles["category-カラーミキサー"]
        category.click()
        XCTAssertEqual(category.label, "カラーミキサー、編集済み")
        capture(window, "EditedCategory")
        window.buttons["レイヤーを追加"].click()
        XCTAssertNotEqual(category.label, "カラーミキサー、編集済み")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(category.label, "カラーミキサー、編集済み")
        category.click()
        XCTAssertNotEqual(category.label, "カラーミキサー、編集済み")
        window.radioButtons["彩度"].click()
        red.coordinate(withNormalizedOffset: CGVector(dx: adjustedSaturation, dy: 0.5)).doubleClick()
        XCTAssertNotEqual(redValue.value as? String, "編集済み")
        window.radioButtons["輝度"].click()
        lightness.coordinate(withNormalizedOffset: CGVector(dx: adjustedLightness, dy: 0.5)).doubleClick()
        category.click()
        XCTAssertNotEqual(category.label, "カラーミキサー、編集済み")
    }

    @MainActor
    private func capture(_ window: XCUIElement, _ name: String) {
        // Xcode can fail the entire test when cropping a window on a secondary display.
        guard CGDisplayBounds(CGMainDisplayID()).contains(window.frame) else {
            print("メイン画面外のため画像を省略: \(name)")
            return
        }
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
