import XCTest

// The outline, a link on a selection, and open quickly: the main path on screen.
final class OutlineLinksUITests: XCTestCase {
  @MainActor private func openNotebook(_ app: XCUIApplication) -> XCUIElement {
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    changeSetting(app, "Apple Pencil only")
    return canvas
  }

  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  // A page gets an outline entry from the ⋯ menu; the entry shows in the sidebar and in the navigator, and a tap
  // on it goes to the page.
  @MainActor func testAnOutlineEntryIsAddedShownAndJumpedTo() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    _ = openNotebook(app)

    chooseMore(app, "Add page to outline")
    app.buttons["Pages"].tap()
    let entry = app.buttons["outlineSidebarEntry"].firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 10), "the outline entry is in the page sidebar")
    // The page takes the width that the sidebar leaves; nothing of it is out of reach on the right.
    let window = app.windows.firstMatch.frame
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    let sidebar = app.descendants(matching: .any)["pageSidebar"].firstMatch
    if window.width > 700 {
      let fits = NSPredicate { _, _ in
        canvas.frame.maxX <= window.maxX + 1 && canvas.frame.minX >= sidebar.frame.minX + 159
      }
      wait(for: [expectation(for: fits, evaluatedWith: nil)], timeout: 5)
    }
    sleep(1)
    keep("outline-sidebar")
    entry.tap()

    chooseMore(app, "Navigate document")
    app.buttons["Contents"].tap()
    XCTAssertTrue(
      app.buttons["outlineNavigatorEntry"].firstMatch.waitForExistence(timeout: 10),
      "the entry is in the navigator's contents")
    keep("outline-navigator")
    app.buttons["outlineNavigatorEntry"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Pages"].waitForExistence(timeout: 5), "the navigator closes on a jump")
  }

  // A selection gets a link to a page of the notebook. Its marker follows it; a tap follows the link, and the
  // Back pill returns to the reader's place.
  @MainActor func testALinkOnASelectionIsMadeFollowedAndLeftWithBack() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    let canvas = openNotebook(app)

    let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3))
    from.press(
      forDuration: 0.05,
      thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35)))
    app.buttons["Lasso"].tap()
    canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.32)).tap()
    XCTAssertTrue(app.buttons["Selection actions"].waitForExistence(timeout: 5), app.debugDescription)
    app.buttons["Selection actions"].tap()
    XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 5), app.debugDescription)
    app.buttons["Link"].tap()

    let field = app.textFields["linkPageField"]
    XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
    field.tap()
    field.typeText("1")
    // The keyboard may cover the button: dismiss it, then save and wait for the sheet to close.
    if app.keyboards.count > 0 { app.keyboards.buttons["Return"].firstMatch.tap() }
    let save = app.buttons["saveLinkButton"]
    XCTAssertTrue(save.waitForExistence(timeout: 5))
    for _ in 0..<2 where field.exists {
      save.tap()
      if field.waitForNonExistence(timeout: 5) { break }
    }
    XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the link sheet closes after Save")

    let marker = app.buttons["linkMarker"].firstMatch
    XCTAssertTrue(marker.waitForExistence(timeout: 10), "the marker shows beside the selection")
    keep("link-marker")
    marker.tap()
    sleep(2)
    keep("after-marker-tap")
    XCTAssertTrue(app.buttons["linkBackPill"].waitForExistence(timeout: 10), "the Back pill is offered")
    app.buttons["linkBackPill"].tap()
    XCTAssertTrue(app.buttons["linkBackPill"].waitForNonExistence(timeout: 5), "Back is used once")
  }

  // Open quickly finds documents by a few letters, and says so when nothing matches.
  @MainActor func testOpenQuicklyFindsADocumentOrSaysThereIsNone() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    _ = openNotebook(app)

    app.buttons["openQuicklyButton"].tap()
    let search = app.textFields["openQuicklyField"]
    XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
    search.tap()
    search.typeText("qzxvw")
    XCTAssertTrue(app.staticTexts["No document matches."].waitForExistence(timeout: 10))
    keep("open-quickly-none")
    search.typeText(String(repeating: "\u{8}", count: 5))
    XCTAssertTrue(
      app.buttons["openQuicklyResult"].firstMatch.waitForExistence(timeout: 10),
      "the notebook of this storage folder is listed")
    keep("open-quickly-results")
  }
}
