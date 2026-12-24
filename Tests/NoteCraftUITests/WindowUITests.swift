import XCTest

// Several windows on the iPad, and the narrow ones that Split View, Slide Over and Stage Manager give.
final class WindowUITests: XCTestCase {
  @MainActor private func launch(_ arguments: [String] = []) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"] + arguments
    launchWithFreshStorage(app)
    XCTAssertTrue(app.buttons["New"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
    return app
  }
  @MainActor private func createNotebook(_ app: XCUIApplication) {
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 10))
    app.buttons["Create"].tap()
    XCTAssertTrue(canvas(app).waitForExistence(timeout: 20))
  }
  @MainActor private func canvas(_ app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)["drawingCanvas"].firstMatch
  }
  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  // The new window shows the document it was opened for, and it is the same document: what is drawn in
  // it is there in the first window too.
  @MainActor func testADocumentOpensInAWindowOfItsOwn() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("one window on the iPhone") }
    let app = launch()
    createNotebook(app)
    app.buttons["Documents"].firstMatch.tap()
    let actions = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Actions for'")).firstMatch
    XCTAssertTrue(actions.waitForExistence(timeout: 10))
    actions.tap()
    let open = app.buttons["Open in New Window"].firstMatch
    XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
    open.tap()
    XCTAssertTrue(canvas(app).waitForExistence(timeout: 30), "the new window shows the document")
    keep("two-windows")
    // Closing its only tab leaves a window with the library; the first one still has the document.
    app.buttons["closeTab"].firstMatch.tap()
    XCTAssertTrue(app.buttons["New"].firstMatch.waitForExistence(timeout: 10))
  }

  // What is on the screen at the widths the iPad gives a window. The pictures are looked at by a person;
  // what is checked is that everything needed to write can be reached.
  @MainActor func testTheAppIsUsableInANarrowWindow() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the iPhone is narrow anyway") }
    for width in [320, 375, 507, 694] {
      let app = launch(["--ui-test-width=\(width)", "--ui-test-height=780"])
      keep("library-\(width)")
      createNotebook(app)
      keep("notebook-\(width)")
      XCTAssertTrue(app.buttons["Documents"].firstMatch.isHittable, "back to the library at \(width)")
      XCTAssertTrue(app.buttons["Undo"].firstMatch.exists, "undo at \(width)")
      openSettings(app)
      keep("settings-\(width)")
      app.terminate()
    }
  }
}
