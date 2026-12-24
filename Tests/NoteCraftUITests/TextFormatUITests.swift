import XCTest

final class TextFormatUITests: XCTestCase {
  // A check list is made from the format bar, continued with Return and ended with Return on an empty item; its
  // boxes are ticked in the editor and with a tap on the page.
  @MainActor func testMakesACheckListAndTicksAnItem() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    changeSetting(app, "Apple Pencil only")
    // Page points, so the positions do not depend on how the page is scaled on screen.
    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
      canvas.coordinate(withNormalizedOffset: CGVector(dx: x / 595, dy: y / 842))
    }

    app.buttons["Text"].tap()
    point(120, 200).tap()
    let field = app.descendants(matching: .any)["inlineTextField"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
    field.typeText("Shopping")
    field.typeText("\n")
    field.typeText("eggs")

    // The caret is on the second line: the check list button makes it an item, and Return adds the next one.
    XCTAssertTrue(app.buttons["Check list"].waitForExistence(timeout: 5), app.debugDescription)
    app.buttons["Check list"].tap()
    field.typeText("\n")
    app.buttons["Bold"].tap()
    field.typeText("milk")
    XCTAssertEqual(field.value as? String, "Shopping\neggs\nmilk")
    let boxes = app.buttons.matching(NSPredicate(format: "label == %@", "Check box"))
    XCTAssertEqual(boxes.count, 2)
    // The box is ticked right in the editor, too.
    boxes.element(boundBy: 0).tap()
    XCTAssertTrue(boxes.element(boundBy: 0).isSelected)
    capture(app, name: "text-format-bar")

    // Return twice ends the list.
    field.typeText("\n\n")
    XCTAssertEqual(boxes.count, 2)
    XCTAssertFalse(app.buttons["Check list"].isSelected)
    field.typeText("Bye")
    capture(app, name: "text-list-ended")

    app.buttons["Done editing text"].tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    capture(app, name: "text-on-the-page")

    // A tap on the second box ticks it on the page; the editor does not open.
    let size = 20.0
    point(120 + size / 2, 200 + size * 1.193 * 2.5).tap()
    XCTAssertFalse(field.waitForExistence(timeout: 2))
    capture(app, name: "text-checked")

    // A tap on a word opens the editor with everything as it was.
    point(120 + size * 2.5, 200 + size * 1.193 * 2.5).tap()
    if !field.waitForExistence(timeout: 3) { point(120 + size * 2.5, 200 + size * 1.193 * 2.5).tap() }
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "Shopping\neggs\nmilk\nBye")
    XCTAssertTrue(boxes.element(boundBy: 1).isSelected, "the tap on the page ticked it")
    capture(app, name: "text-again")
  }

  @MainActor private func capture(_ app: XCUIApplication, name: String) {
    let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    image.name = name
    image.lifetime = .keepAlways
    add(image)
  }
}
