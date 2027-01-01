import AppKit
import CoreGraphics
import XCTest

final class InspectorTests: XCTestCase {
    @MainActor
    func testBrowsingHistoryRestoresPhotoAndGridSelection() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let photos = directory.appending(path: "History Photos", directoryHint: .isDirectory)

        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        guard identifier.hasPrefix("com.yusukematsumoto.luri.uitest.") else {
            return XCTFail("UIテスト専用のアプリを指定してください")
        }
        let app = XCUIApplication(url: url)
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        app.open(photos)
        let window = app.windows["editor"]
        let folder = window.buttons["History Photos"]
        XCTAssertTrue(folder.waitForExistence(timeout: 15))
        folder.click()

        let back = window.buttons["戻る"]
        let forward = window.buttons["進む"]
        let backInitiallyEnabled = back.isEnabled
        let preview = window.descendants(matching: .any)["photo-preview"]
        let grid = window.descendants(matching: .any)["photo-grid"]
        let a = grid.buttons["a.jpg"]
        XCTAssertTrue(a.waitForExistence(timeout: 15))
        a.click()
        let selected = grid.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", "a.jpg"))
        XCTAssertTrue(selected.firstMatch.waitForExistence(timeout: 5))
        a.doubleClick()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        window.buttons.matching(identifier: "b.jpg").firstMatch.click()
        XCTAssertEqual(window.title, "b.jpg")

        func waitForTitle(_ title: String) {
            let expected = app.windows.matching(NSPredicate(format: "identifier == %@ AND title == %@", "editor", title))
            XCTAssertTrue(expected.firstMatch.waitForExistence(timeout: 5), "期待: \(title)、実際: \(window.title)")
        }

        back.click()
        waitForTitle("a.jpg")
        back.click()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        XCTAssertTrue(selected.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(back.isEnabled, backInitiallyEnabled)
        capture(window, "BrowsingHistoryRestoredGrid")
        forward.click()
        waitForTitle("a.jpg")
        forward.click()
        waitForTitle("b.jpg")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertFalse(forward.isEnabled)

        // Scrolling the photo with a mouse wheel must leave the browsing history unchanged.
        preview.scroll(byDeltaX: 0, deltaY: 20)
        XCTAssertEqual(window.title, "b.jpg")
        XCTAssertTrue(back.isEnabled)
        XCTAssertFalse(forward.isEnabled)
    }

    @MainActor
    func testPhotoZoomAndReturnToGrid() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        guard identifier.hasPrefix("com.yusukematsumoto.luri.uitest.") else {
            return XCTFail("UIテスト専用のアプリを指定してください")
        }
        let app = XCUIApplication(url: url)
        app.launchEnvironment["LURI_UI_TEST_ASSISTANT"] = "1"
        app.launchArguments = ["-appearanceMode", "ライト", "-assistantEnabled", "YES"]
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        app.open(directory.appending(path: "zoom.jpg"))
        let window = app.windows["editor"]
        let photoRow = window.buttons.matching(identifier: "zoom.jpg").firstMatch
        XCTAssertTrue(photoRow.waitForExistence(timeout: 15))
        photoRow.click()
        let zoom = window.descendants(matching: .any)["canvas-zoom"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 15))
        let fit = try XCTUnwrap(zoom.value as? String)
        XCTAssertNotEqual(fit, "100%")
        func zoomShowing(_ percentage: String) -> XCUIElement {
            window.descendants(matching: .any).matching(
                NSPredicate(format: "identifier == %@ AND value == %@", "canvas-zoom", percentage)
            ).firstMatch
        }

        zoom.click()
        zoom.menuItems["100%（等倍）"].click()
        XCTAssertTrue(zoomShowing("100%").waitForExistence(timeout: 5))
        zoom.click()
        zoom.menuItems["全体表示"].click()
        XCTAssertTrue(zoomShowing(fit).waitForExistence(timeout: 5))

        let photo = window.descendants(matching: .any)["photo-preview"]
        let center = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        center.click()
        XCTAssertTrue(zoomShowing("100%").waitForExistence(timeout: 5))
        center.click()
        XCTAssertTrue(zoomShowing(fit).waitForExistence(timeout: 5))

        let split = window.descendants(matching: .any)["分割比較"].firstMatch
        let boundary = window.descendants(matching: .any)["比較境界"]
        split.click()
        XCTAssertTrue(boundary.waitForExistence(timeout: 5))
        capture(window, "CanvasControls")
        zoom.hover()
        capture(window, "CanvasZoomHover")
        split.click()
        XCTAssertTrue(boundary.waitForNonExistence(timeout: 5))

        let assistant = window.buttons["AI現像"]
        let input = window.descendants(matching: .any)["assistant-instruction"]
        assistant.click()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        assistant.click()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))

        center.doubleClick()
        XCTAssertTrue(zoom.waitForNonExistence(timeout: 5))
        let tile = window.buttons.matching(
            NSPredicate(format: "label == %@ AND selected == true", "zoom.jpg")
        ).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.doubleClick()
        XCTAssertTrue(zoomShowing(fit).waitForExistence(timeout: 5))

        let screen = try XCTUnwrap(NSScreen.screens.first)
        let regular = window.frame
        let visible = screen.visibleFrame
        let windowFrame = [regular.minX, screen.frame.maxY - regular.maxY, 760, regular.height,
                           visible.minX, visible.minY, visible.width, visible.height]
            .map { String(Int($0)) }.joined(separator: " ")
        app.terminate()
        app.launchArguments = ["-appearanceMode", "ダーク", "-NSWindow Frame editor", windowFrame]
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertLessThan(window.frame.width, 860)
        XCTAssertTrue(photoRow.waitForExistence(timeout: 10))
        photoRow.doubleClick()
        XCTAssertTrue(zoom.waitForExistence(timeout: 5))
        XCTAssertTrue(zoom.isHittable)
        XCTAssertTrue(assistant.isHittable)
        zoom.hover()
        capture(window, "CanvasNarrowDark")
    }

    @MainActor
    func testMaskPaintingAndGuides() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        guard identifier.hasPrefix("com.yusukematsumoto.luri.uitest.") else {
            return XCTFail("UIテスト専用のアプリを指定してください")
        }
        let app = XCUIApplication(url: url)
        app.launch()
        app.open(directory.appending(path: "sample.jpg"))
        addTeardownBlock { @MainActor in app.terminate() }
        let window = app.windows["editor"]
        XCTAssertTrue(window.staticTexts["Luri"].waitForExistence(timeout: 5))
        let photo = window.buttons.matching(identifier: "sample.jpg").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        photo.click()
        XCTAssertTrue(window.staticTexts["基本補正"].waitForExistence(timeout: 15))
        let add = window.buttons["マスクを追加"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let canvas = window.descendants(matching: .any)["photo-preview"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        func choose(_ name: String) {
            app.descendants(matching: .any)["mask-add"].click()
            app.menuItems[name].click()
        }
        let left = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.4))
        let right = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.4))
        let personBadge = window.buttons["人物"]
        let skyBadge = window.buttons["空"]
        XCTAssertTrue(personBadge.waitForExistence(timeout: 5))
        personBadge.click()
        skyBadge.click()
        XCTAssertEqual(canvas.value as? String, "追加 人物、追加 空")
        XCTAssertEqual(personBadge.value as? String, "適用中")
        XCTAssertEqual(skyBadge.value as? String, "適用中")
        capture(window, "MaskBadgesApplied")
        personBadge.click()
        XCTAssertEqual(canvas.value as? String, "追加 空")
        XCTAssertNotEqual(personBadge.value as? String, "適用中")
        XCTAssertEqual(skyBadge.value as? String, "適用中")
        capture(window, "MaskPersonRemoved")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(canvas.value as? String, "追加 人物、追加 空")
        window.buttons["マスク設定"].click()
        let sky = app.buttons["2  追加・空"]
        XCTAssertTrue(sky.waitForExistence(timeout: 5))
        sky.click()
        XCTAssertEqual(sky.value as? String, "選択中")
        capture(window, "MaskBadges")
        left.click()
        XCTAssertTrue(sky.waitForNonExistence(timeout: 5))
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("z", modifierFlags: .command)
        choose("ブラシ")
        left.click(forDuration: 0.1, thenDragTo: right)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).click()
        XCTAssertEqual(canvas.value as? String, "追加 ブラシ、追加 ブラシ")
        app.buttons["消しゴム"].click()
        left.click()
        XCTAssertEqual(canvas.value as? String, "追加 ブラシ、追加 ブラシ、減算 ブラシ")
        let display = window.descendants(matching: .any)["mask-display"]
        for mode in ["選択した範囲", "非表示", "補正範囲"] {
            display.click()
            app.menuItems[mode].click()
            XCTAssertEqual(display.value as? String, mode)
        }
        window.buttons["手のひら"].click()
        left.click(forDuration: 0.1, thenDragTo: right)
        XCTAssertEqual(canvas.value as? String, "追加 ブラシ、追加 ブラシ、減算 ブラシ")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(canvas.value as? String, "追加 ブラシ、追加 ブラシ")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(canvas.value as? String, "追加 ブラシ、追加 ブラシ、減算 ブラシ")
        window.buttons["ブラシ"].click()
        capture(window, "MaskBrush")
        choose("線形グラデーション")
        left.click(forDuration: 0.1, thenDragTo: right)
        XCTAssertTrue((canvas.value as? String)?.hasSuffix("追加 線形グラデーション") == true)
        capture(window, "MaskLinear")
        choose("円形グラデーション")
        left.click(forDuration: 0.1, thenDragTo: right)
        capture(window, "MaskRadial")
        let done = window.buttons["完了"]
        done.click()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        let edit = window.buttons["マスクを編集（5）"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue((canvas.value as? String)?.hasSuffix("追加 円形グラデーション") == true)
        done.click()
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(window.buttons["マスクを編集（5）"].exists)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(window.buttons["マスクを編集（4）"].waitForExistence(timeout: 5))
        window.buttons["マスクと適用量をリセット"].click()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
    }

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
        app.launch()
        app.open(directory.appending(path: "sample.jpg"))
        addTeardownBlock { @MainActor in app.terminate() }
        let window = app.windows["editor"]
        XCTAssertTrue(window.staticTexts["Luri"].waitForExistence(timeout: 5))
        let photo = window.buttons.matching(identifier: "sample.jpg").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        photo.click()
        XCTAssertTrue(window.staticTexts["基本補正"].waitForExistence(timeout: 15))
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
        let reset = window.buttons["カラーミキサーをリセット"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.click()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(category.label, "カラーミキサー、編集済み")
        category.click()
        window.radioButtons["彩度"].click()
        XCTAssertEqual(red.normalizedSliderPosition, 0.5, accuracy: 0.01)
        window.radioButtons["輝度"].click()
        XCTAssertEqual(lightness.normalizedSliderPosition, 0.5, accuracy: 0.01)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(lightness.normalizedSliderPosition, adjustedLightness)
        window.radioButtons["彩度"].click()
        XCTAssertEqual(red.normalizedSliderPosition, adjustedSaturation)
        window.radioButtons["色相"].click()
        category.click()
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
    func testAssistantConnectionSettingControlsModelAvailability() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        XCTAssertTrue(identifier.hasPrefix("com.yusukematsumoto.luri.uitest."))
        let app = XCUIApplication(url: url)
        app.launchEnvironment["LURI_UI_TEST_ASSISTANT"] = "1"
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        let photo = directory.appending(path: "assistant-connection.jpg")
        let window = app.windows["editor"]
        let button = window.buttons["AI現像"]
        let input = window.descendants(matching: .any)["assistant-instruction"]
        let models = window.buttons["モデルと推論強度"]

        func openPhoto() {
            app.open(photo)
            let row = window.buttons.matching(identifier: photo.lastPathComponent).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15))
            row.click()
            XCTAssertTrue(window.buttons["編集前"].waitForExistence(timeout: 15))
        }

        func toggleConnection() {
            app.typeKey(",", modifierFlags: .command)
            let category = window.buttons["AI 自動現像"]
            XCTAssertTrue(category.waitForExistence(timeout: 5))
            category.click()
            let toggle = window.descendants(matching: .any)["assistant-connection"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.click()
            capture(window, "CodexConnectionSetting")
            window.buttons["アプリに戻る"].click()
        }

        openPhoto()
        XCTAssertFalse(button.exists)
        XCTAssertFalse(input.exists)
        toggleConnection()
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertFalse(input.exists)
        button.click()
        XCTAssertTrue(models.waitForExistence(timeout: 10))
        toggleConnection()
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))
        XCTAssertFalse(input.exists)
        XCTAssertFalse(models.exists)
        capture(window, "CodexOffEditor")

        app.terminate()
        app.launch()
        openPhoto()
        XCTAssertFalse(button.exists)
        XCTAssertFalse(input.exists)
    }

    @MainActor
    func testAssistantReviewLimitChoicesAndPersistence() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        XCTAssertTrue(identifier.hasPrefix("com.yusukematsumoto.luri.uitest."))
        let app = XCUIApplication(url: url)
        app.launchEnvironment["LURI_UI_TEST_ASSISTANT"] = "1"
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        let window = app.windows["editor"]
        let picker = window.descendants(matching: .any)["assistant-review-limit"]

        func openSettings() {
            let photo = directory.appending(path: "sample.jpg")
            app.open(photo)
            XCTAssertTrue(window.buttons[photo.lastPathComponent].firstMatch.waitForExistence(timeout: 15))
            app.typeKey(",", modifierFlags: .command)
            let category = window.buttons["AI 自動現像"]
            XCTAssertTrue(category.waitForExistence(timeout: 5))
            category.click()
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
        }

        openSettings()
        XCTAssertEqual(picker.value as? String, "5回")
        picker.click()
        let options = picker.menuItems
        XCTAssertTrue(options["20回"].waitForExistence(timeout: 5))
        XCTAssertEqual(options.count, 4)
        for option in ["5回", "10回", "15回"] {
            XCTAssertTrue(options[option].exists)
        }
        options["20回"].click()
        XCTAssertEqual(picker.value as? String, "20回")
        capture(window, "AssistantReviewLimit")

        app.terminate()
        app.launch()
        openSettings()
        XCTAssertEqual(picker.value as? String, "20回")
    }

    @MainActor
    func testAssistantConnectsWithBundledServer() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["LURI_UI_LIVE_CODEX"] == "1" else {
            throw XCTSkip("Set LURI_UI_LIVE_CODEX=1 to check the existing ChatGPT login.")
        }
        continueAfterFailure = false
        let path = try XCTUnwrap(environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        XCTAssertTrue(identifier.hasPrefix("com.yusukematsumoto.luri.uitest."))
        let app = XCUIApplication(url: url)
        app.launchArguments = ["-assistantEnabled", "YES"]
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        let photo = directory.appending(path: "assistant-connection.jpg")
        app.open(photo)
        let window = app.windows["editor"]
        let photoRow = window.buttons.matching(identifier: photo.lastPathComponent).firstMatch
        XCTAssertTrue(photoRow.waitForExistence(timeout: 15))
        photoRow.click()
        let assistant = window.buttons["AI現像"]
        XCTAssertTrue(assistant.waitForExistence(timeout: 15))
        assistant.click()
        let models = window.buttons["モデルと推論強度"]
        XCTAssertTrue(models.waitForExistence(timeout: 30))
        let selection = try XCTUnwrap(models.value as? String)
        XCTAssertFalse(selection.isEmpty)
        XCTAssertFalse(selection.contains("利用不可"))
        let evidence = XCTAttachment(screenshot: window.screenshot())
        evidence.name = "Bundled Codex App Server model"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    @MainActor
    func testAssistantReviewsTrialAndAppliesOnce() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        guard identifier.hasPrefix("com.yusukematsumoto.luri.uitest.") else {
            return XCTFail("UIテスト専用のアプリを指定してください")
        }
        let photo = directory.appending(path: "assistant.jpg")
        let app = XCUIApplication(url: url)
        app.launchEnvironment["LURI_UI_TEST_ASSISTANT"] = "1"
        app.launchArguments = ["-assistantEnabled", "YES"]
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        app.open(photo)
        let window = app.windows["editor"]
        let photoRow = window.buttons.matching(identifier: photo.lastPathComponent).firstMatch
        XCTAssertTrue(photoRow.waitForExistence(timeout: 15))
        photoRow.click()
        let assistant = window.buttons["AI現像"]
        XCTAssertTrue(assistant.waitForExistence(timeout: 15))
        assistant.click()
        let input = window.descendants(matching: .any)["assistant-instruction"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let modelControls = window.buttons["モデルと推論強度"]
        XCTAssertTrue(modelControls.waitForExistence(timeout: 5))
        modelControls.click()
        for y in [0.25, 0.75] {
            let control = app.buttons["assistant-model-selection"]
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).click()
            let model = app.buttons["UI Test"]
            XCTAssertTrue(model.waitForExistence(timeout: 5))
            model.click()
            XCTAssertTrue(control.waitForExistence(timeout: 5))
        }
        modelControls.click()
        input.click()
        input.typeText("Brighten the shadows")
        let send = window.buttons["送信"]
        XCTAssertTrue(send.isEnabled)
        send.click()
        let stop = window.buttons["停止"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertFalse(send.exists)
        let progressRows = window.buttons.matching(identifier: "assistant-progress")
        let progress = progressRows.firstMatch
        let iterationCounts = window.staticTexts.matching(NSPredicate(
            format: "label MATCHES %@", #"\d+\s*/\s*\d+\s*回|再評価\s*\d+\s*回目"#
        ))
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        progress.click()
        XCTAssertTrue(window.descendants(matching: .any)["assistant-summary-2"].waitForExistence(timeout: 5))
        XCTAssertTrue(stop.exists)
        XCTAssertFalse(iterationCounts.firstMatch.exists)
        capture(window, "AssistantProcessing")
        progress.click()

        let result = window.staticTexts["現像を適用しました"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "作業内容")
        XCTAssertLessThan(progress.frame.midY, result.frame.midY)
        XCTAssertFalse(window.buttons["元に戻す"].exists)
        XCTAssertFalse(window.buttons["元の写真と比較"].exists)
        let aiLayers = window.checkBoxes.matching(NSPredicate(format: "label MATCHES %@", #"\d+\s+AI"#))
        XCTAssertEqual(aiLayers.count, 1)
        progress.click()
        XCTAssertTrue(window.descendants(matching: .any)["assistant-reason-1"].waitForExistence(timeout: 5))
        XCTAssertTrue(window.descendants(matching: .any)["assistant-summary-2"].exists)
        XCTAssertFalse(iterationCounts.firstMatch.exists)
        capture(window, "AssistantReview")
        progress.click()

        input.click()
        input.typeText("Brighten the photo again")
        send.click()
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.click()
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["停止しました。"].waitForExistence(timeout: 5))
        XCTAssertEqual(progressRows.count, 2)
        XCTAssertEqual(aiLayers.count, 1)
    }

    @MainActor
    func testReferencePageQuestionSurvivesRelaunch() throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LURI_UI_DIR"])
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        let url = directory.appending(path: "LURI.app")
        let identifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        guard identifier.hasPrefix("com.yusukematsumoto.luri.uitest.") else {
            return XCTFail("UIテスト専用のアプリを指定してください")
        }
        let photo = directory.appending(path: "reference-chat.jpg")
        let app = XCUIApplication(url: url)
        app.launchEnvironment["LURI_UI_TEST_ASSISTANT"] = "1"
        app.launchArguments = ["-assistantEnabled", "YES"]
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        app.open(photo)
        let window = app.windows["editor"]
        let assistant = window.buttons["AI現像"]
        let referencePhoto = window.buttons.matching(identifier: photo.lastPathComponent).firstMatch
        XCTAssertTrue(referencePhoto.waitForExistence(timeout: 15))
        referencePhoto.click()
        XCTAssertTrue(assistant.waitForExistence(timeout: 15))
        assistant.click()

        let addImage = window.buttons["参考画像ファイルを追加"]
        XCTAssertTrue(addImage.waitForExistence(timeout: 5))
        addImage.click()
        XCTAssertTrue(app.buttons["開く"].waitForExistence(timeout: 5))
        app.buttons["キャンセル"].click()

        let input = window.descendants(matching: .any)["assistant-instruction"]
        input.click()
        input.typeText("Match the shadows https://reference.example/gallery")
        let send = window.buttons["送信"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(send.isEnabled)
        send.click()
        let useSecond = window.buttons["候補 2"]
        XCTAssertTrue(useSecond.waitForExistence(timeout: 10))
        XCTAssertTrue(window.staticTexts["回答待ち"].exists)
        XCTAssertFalse(window.staticTexts["現像を適用しました"].exists)
        capture(window, "ReferenceQuestion")

        app.terminate()
        app.launch()
        app.open(photo)
        XCTAssertTrue(referencePhoto.waitForExistence(timeout: 15))
        referencePhoto.click()
        XCTAssertTrue(assistant.waitForExistence(timeout: 15))
        if !input.exists { assistant.click() }
        XCTAssertTrue(useSecond.waitForExistence(timeout: 10))
        XCTAssertTrue(window.staticTexts["回答待ち"].exists)
        XCTAssertTrue(useSecond.isEnabled)
        useSecond.click()
        XCTAssertTrue(window.staticTexts["現像を適用しました"].waitForExistence(timeout: 20))
        let layer = window.checkBoxes.matching(NSPredicate(format: "label MATCHES %@", #"2\s+AI"#)).firstMatch
        XCTAssertTrue(layer.exists)
        capture(window, "ReferenceResult")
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
