import XCTest

final class CropPictureUITests: XCTestCase {
  // A picture is selected with the lasso, cropped from its handles and the page shows the crop.
  // The sheet is shown for a look in light and dark (the attachments are the screenshots).
  @MainActor func testCroppingAPictureFromItsHandles() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-test-reset-input", "--ui-test-picture",
      "--ui-test-storage=Crop-\(UUID().uuidString.prefix(8))",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))

    app.buttons["Lasso"].tap()
    // The picture sits at the top left third of the page, so a tap there selects it.
    canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.31)).tap()
    XCTAssertTrue(app.buttons["Crop picture"].waitForExistence(timeout: 5))
    capture(app, name: "Picture selected")
    app.buttons["Crop picture"].tap()

    let right = app.descendants(matching: .any)["Crop right edge"].firstMatch
    XCTAssertTrue(right.waitForExistence(timeout: 10))
    capture(app, name: "Crop sheet")
    let start = right.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: -80, dy: 0)))
    capture(app, name: "Crop sheet after dragging the right edge")
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Crop picture"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.descendants(matching: .any)["Crop right edge"].exists)
    capture(app, name: "Cropped picture")
  }

  @MainActor private func capture(_ app: XCUIApplication, name: String) {
    let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    image.name = name
    image.lifetime = .keepAlways
    add(image)
  }
}
