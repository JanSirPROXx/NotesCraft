import XCTest

// The library's search looks into the documents of the storage folder, also into those nobody has opened.
final class LibrarySearchUITests: XCTestCase {
  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  @MainActor func testAWordInAPDFThatWasNeverOpenedIsFoundAndItsPageOpens() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input", "--ui-test-documents"]
    launchWithFreshStorage(app)
    let field = app.textFields["Search library"]
    XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
    field.tap()
    field.typeText("photosynthesis")
    let row = app.buttons.matching(identifier: "libraryHit").matching(
      NSPredicate(format: "label CONTAINS 'Page 5'")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 30), app.debugDescription)
    XCTAssertTrue(app.buttons.matching(identifier: "libraryHitDocument").count == 2, "the PDF and the text document")
    keep("library-search")
    let all = app.buttons["libraryHitAll"].firstMatch
    XCTAssertTrue(all.exists, "five pages have the word, three are shown")
    all.tap()
    XCTAssertTrue(
      app.buttons.matching(identifier: "libraryHit").matching(NSPredicate(format: "label CONTAINS 'Page 8'"))
        .firstMatch.waitForExistence(timeout: 5))
    row.tap()
    let search = app.textFields["documentSearchField"]
    XCTAssertTrue(search.waitForExistence(timeout: 20), "the document opens with the same search")
    XCTAssertEqual(search.value as? String, "photosynthesis")
    XCTAssertTrue(app.buttons["Search result page 5"].waitForExistence(timeout: 10))
    keep("library-search-opened")
  }
}
