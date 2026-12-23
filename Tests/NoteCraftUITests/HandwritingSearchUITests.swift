import XCTest

// Finding a handwritten word. What is "read" is fixed by the launch argument (a word with "?" was not read
// with certainty), so this is about searching and not about how well a simulator reads.
final class HandwritingSearchUITests: XCTestCase {
  @MainActor private func openNotebook() -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input", "--ui-test-handwriting=Sitzung Budget?"]
    launchWithFreshStorage(app)
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20), app.debugDescription)
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    XCTAssertTrue(app.descendants(matching: .any)["drawingCanvas"].firstMatch.waitForExistence(timeout: 10))
    return app
  }
  // On an iPhone the toolbar is wider than the screen and scrolls: the search is at its start, More at its end.
  @MainActor private func toolbarButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
    let button = app.buttons[name].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), name)
    let bar = app.scrollViews.containing(.button, identifier: name).firstMatch
    var turns = 0
    while turns < 4, button.frame.maxX > app.frame.width || button.frame.minX < 0 {
      if button.frame.minX < 0 { bar.swipeRight() } else { bar.swipeLeft() }
      turns += 1
    }
    return button
  }
  @MainActor private func openSearch(_ app: XCUIApplication) -> XCUIElement {
    toolbarButton(app, "Search text").tap()
    let field = app.textFields["documentSearchField"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    return field
  }
  // The page with the writing is the third and the only one with strokes.
  @MainActor private func writtenPage(_ app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(
      NSPredicate(format: "identifier == 'drawingCanvas' AND value CONTAINS '8 strokes'")
    ).firstMatch
  }
  // The canvas lies under the surface that scrolls and zooms, so it is never "hittable".
  @MainActor private func waitForWrittenPageInView(_ app: XCUIApplication) -> Bool {
    let inView = NSPredicate { _, _ in
      let page = self.writtenPage(app)
      guard page.exists else { return false }
      let shown = page.frame.intersection(app.scrollViews["notebookScrollView"].frame)
      return !shown.isNull && shown.height > page.frame.height / 4
    }
    let expectation = XCTNSPredicateExpectation(predicate: inView, object: nil)
    return XCTWaiter().wait(for: [expectation], timeout: 15) == .completed
  }
  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  @MainActor func testAHandwrittenWordIsFoundAndItsPageOpens() throws {
    let app = openNotebook()
    let field = openSearch(app)
    field.typeText("sitzung")
    let result = app.buttons["Search result page 3"]
    XCTAssertTrue(result.waitForExistence(timeout: 30), "the word on page 3 is found")
    XCTAssertEqual(result.value as? String, "Handwriting")
    result.tap()
    XCTAssertTrue(waitForWrittenPageInView(app), "its page is in front")
    keep("handwriting-found")

    // A word that was not read with certainty is listed, but not as a match.
    app.buttons["Done"].firstMatch.tap()
    _ = openSearch(app)
    field.typeText("budget")
    XCTAssertTrue(result.waitForExistence(timeout: 10))
    XCTAssertEqual(result.value as? String, "Possible match")
    keep("handwriting-possible")
  }

  @MainActor func testTheLibraryFindsHandwritingUntilItIsSwitchedOff() throws {
    let app = openNotebook()
    // Leaving the notebook does not lose what is still to be read: it stays open.
    app.buttons["Documents"].firstMatch.tap()
    let field = app.textFields["Search library"]
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    field.tap()
    field.typeText("sitzung")
    let hit = app.buttons["handwritingHit"].firstMatch
    XCTAssertTrue(hit.waitForExistence(timeout: 40), app.debugDescription)
    keep("handwriting-library")
    hit.tap()
    let search = app.textFields["documentSearchField"]
    XCTAssertTrue(search.waitForExistence(timeout: 10), "the document opens with the same search")
    XCTAssertEqual(search.value as? String, "sitzung")
    XCTAssertTrue(app.buttons["Search result page 3"].waitForExistence(timeout: 10))
    XCTAssertTrue(waitForWrittenPageInView(app), "on the page the word is on")
    keep("handwriting-opened-from-library")
    app.buttons["Done"].firstMatch.tap()

    toolbarButton(app, "More").tap()
    app.buttons["Settings"].tap()
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 30), "Settings opens")
    let toggle = app.switches["Find handwriting"]
    scrollSheet(app, to: toggle)
    XCTAssertEqual(toggle.value as? String, "1", "it is on unless somebody switches it off")
    flip(toggle)
    XCTAssertEqual(toggle.value as? String, "0")
    app.buttons["Done"].firstMatch.tap()
    _ = openSearch(app)
    search.typeText("sitzung")
    XCTAssertTrue(app.staticTexts["noSearchMatches"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Search result page 3"].exists)
  }
}
