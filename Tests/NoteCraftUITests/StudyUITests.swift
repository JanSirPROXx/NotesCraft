import XCTest

final class StudyUITests: XCTestCase {
  // A notebook with two cards (strips of tape): study both, and the summary comes up.
  @MainActor func testStudyingTwoCardsEndsWithTheSummary() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-test-reset-input", "--ui-test-study",
      "--ui-test-storage=Study-\(UUID().uuidString.prefix(8))",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()

    chooseMore(app, "studyMenu")
    for _ in 0..<2 {
      let reveal = app.buttons["studyShowAnswer"]
      XCTAssertTrue(reveal.waitForExistence(timeout: 30))
      reveal.tap()
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = "study-answer"
      shot.lifetime = .keepAlways
      add(shot)
      let good = app.buttons["studyAnswer-4"]
      XCTAssertTrue(good.waitForExistence(timeout: 10))
      good.tap()
    }
    XCTAssertTrue(app.descendants(matching: .any)["studySummary"].waitForExistence(timeout: 15))
    let summary = XCTAttachment(screenshot: app.screenshot())
    summary.name = "study-summary"
    summary.lifetime = .keepAlways
    add(summary)
  }
}
