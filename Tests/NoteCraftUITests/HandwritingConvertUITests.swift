import XCTest

// Selection ▸ Convert to text: the writing of a selection is read into a sheet, and "Replace handwriting"
// puts one text box in its place. What is read is fixed by the launch argument (a word with "?" was not read
// with certainty), so this is about the path on screen and not about how well a simulator reads.
final class HandwritingConvertUITests: XCTestCase {
  @MainActor private func openWrittenPage() -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input", "--ui-test-handwriting=Sitzung Budget?"]
    launchWithFreshStorage(app)
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20), app.debugDescription)
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    XCTAssertTrue(app.descendants(matching: .any)["drawingCanvas"].firstMatch.waitForExistence(timeout: 10))
    // The writing is on the third page: a search finds it and opens that page.
    let search = app.buttons["Search text"].firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    search.tap()
    let field = app.textFields["documentSearchField"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText("sitzung")
    let result = app.buttons["Search result page 3"]
    XCTAssertTrue(result.waitForExistence(timeout: 30), "the word on page 3 is found")
    result.tap()
    app.buttons["Done"].firstMatch.tap()
    return app
  }
  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  @MainActor func testSelectedWritingIsConvertedAndReplacedByAText() throws {
    let app = openWrittenPage()
    // The page with the writing is the one with eight strokes; the others are empty.
    let canvas = app.descendants(matching: .any).matching(
      NSPredicate(format: "identifier == 'drawingCanvas' AND value CONTAINS '8 strokes'")
    ).firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10), "the page with the writing is in front")

    // A tap with the lasso on a stroke selects it; its menu offers the conversion.
    app.buttons["Lasso"].tap()
    let stroke = canvas.coordinate(withNormalizedOffset: CGVector(dx: 105.0 / 595, dy: 206.0 / 842))
    stroke.tap()
    XCTAssertTrue(app.buttons["Selection actions"].waitForExistence(timeout: 5), app.debugDescription)
    app.buttons["Selection actions"].tap()
    let convert = app.buttons["Convert to text"]
    XCTAssertTrue(convert.waitForExistence(timeout: 5), app.debugDescription)
    convert.tap()

    // The sheet reads at once; the words come with it, and the unsure one is underlined.
    let text = app.textViews["convertText"]
    XCTAssertTrue(text.waitForExistence(timeout: 20), app.debugDescription)
    XCTAssertTrue((text.value as? String ?? "").contains("Sitzung"), "what was read is shown")
    keep("convert-sheet")
    app.buttons["Replace handwriting"].tap()
    XCTAssertTrue(app.textViews["convertText"].waitForNonExistence(timeout: 10), "the sheet closes")
    let replaced = app.descendants(matching: .any).matching(
      NSPredicate(format: "identifier == 'drawingCanvas' AND value CONTAINS '7 strokes'")
    ).firstMatch
    XCTAssertTrue(replaced.waitForExistence(timeout: 5), "the selected writing is replaced, the rest stays")
    keep("convert-replaced")
  }
}
