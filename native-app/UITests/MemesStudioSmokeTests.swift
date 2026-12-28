import XCTest

/// Runs the actual debug iPhone application in the simulator. Real generation
/// remains gated: no weights, no fake videos, no claim of Neural Engine support.
final class MemesStudioSmokeTests: XCTestCase {
    private func waitLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20) {
        let condition = NSPredicate(format:"exists == true AND label CONTAINS %@",text)
        let expectation = XCTNSPredicateExpectation(predicate:condition,object:element)
        XCTAssertEqual(XCTWaiter.wait(for:[expectation],timeout:timeout),.completed)
    }
    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication, downward: Bool) {
        for _ in 0..<5 {
            if element.exists && element.isHittable { return }
            if downward { app.swipeUp() } else { app.swipeDown() }
        }
    }
    func testActualImportFailureMissingModelsAndSessionRestore() throws {
        let app=XCUIApplication()
        app.launchArguments=["--ui-smoke"]
        app.launch()
        XCTAssertTrue(app.staticTexts["MEMES & SHI"].waitForExistence(timeout:20))
        let imported=app.descendants(matching:.any)["reference-name"].firstMatch
        let valid=app.buttons["import-ui-fixture"]
        XCTAssertTrue(valid.waitForExistence(timeout:15))
        valid.tap()
        waitLabel(imported,contains:"UI-smoke-reference.mp4")
        // With no actual model assets, production generation stays disabled.
        let download=app.buttons["Download verified FastWan (9.55 GB, Wi-Fi)"]
        bringIntoView(download,in:app,downward:true)
        XCTAssertTrue(download.waitForExistence(timeout:10))
        XCTAssertFalse(download.isEnabled, "Qwen must pass on the actual phone before installing FastWan")
        let generate=app.buttons["generate-variants"]
        bringIntoView(generate,in:app,downward:true)
        XCTAssertTrue(generate.waitForExistence(timeout:10))
        XCTAssertFalse(generate.isEnabled)
        bringIntoView(app.staticTexts["No completed videos yet."],in:app,downward:true)
        XCTAssertTrue(app.staticTexts["No completed videos yet."].waitForExistence(timeout:10))
        bringIntoView(app.buttons["import-ui-invalid"],in:app,downward:false)
        app.buttons["import-ui-invalid"].tap()
        bringIntoView(app.descendants(matching:.any)["studio-error"].firstMatch,in:app,downward:true)
        XCTAssertTrue(app.descendants(matching:.any)["studio-error"].firstMatch.waitForExistence(timeout:15))
        XCTAssertFalse(generate.isEnabled)
        app.terminate()
        app.launch()
        // No debug fixture import this time; app must recover its real session.
        waitLabel(app.descendants(matching:.any)["reference-name"].firstMatch,contains:"UI-smoke-reference.mp4")
        bringIntoView(app.buttons["generate-variants"],in:app,downward:true)
        XCTAssertTrue(app.buttons["generate-variants"].exists)
        XCTAssertFalse(app.buttons["generate-variants"].isEnabled)
    }
}
