import XCTest

// Writes short strokes on a page that already holds 1620 strokes: the load under which a stroke must
// still feel instant. It asserts little; it is the workload for a Time Profiler or hitch recording
// (a finger draws on the iPhone, so run it there):
//   xcrun xctrace record --template 'Time Profiler' --device <iPhone simulator> --all-processes ...
final class WritingProfileUITests: XCTestCase {
  @MainActor func testWritingOnAFullPage() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    // A new storage folder in the app's own Documents: no folder picker, and no notebook from the
    // last run to open again.
    app.launchArguments = [
      "--ui-test-reset-input", "--ui-test-dense-notebook",
      "--ui-test-storage=WritingProfile-\(UUID().uuidString.prefix(8))",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    app.buttons["New"].tap()
    app.buttons["Notebook"].tap()
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any).matching(identifier: "drawingCanvas").firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 20))
    // A test only has fingers, and on the iPad a finger draws nothing until it is allowed to.
    if UIDevice.current.userInterfaceIdiom == .pad { changeSetting(app, "Apple Pencil only") }
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    let before = canvas.value as? String
    for n in 0..<40 {
      let x = 0.12 + Double(n % 8) * 0.09
      let y = 0.25 + Double(n / 8) * 0.07
      canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(
        forDuration: 0.02,
        thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: x + 0.05, dy: y + 0.03)))
    }
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    XCTAssertNotEqual(canvas.value as? String, before, "the strokes reached the page")
  }
}
