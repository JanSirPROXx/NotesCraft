import UIKit
import XCTest

extension XCTestCase {
  // The control of a switch sits at the trailing end of its row; the middle of the row is its label.
  @MainActor func flip(_ toggle: XCUIElement, at x: Double = 0.93) {
    toggle.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
  }
  // The settings sheet lists lazily: drag it up in small steps until the control is on screen and
  // clear of the title bar that the list scrolls under. A drag that ends in a hold has no momentum.
  @MainActor func scrollSheet(_ app: XCUIApplication, to element: XCUIElement) {
    let bar = app.navigationBars["Settings"]
    let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
    var steps = 0
    func placed() -> Bool {
      guard element.exists, element.isHittable else { return false }
      // A row that still sticks out below the sheet counts as hittable, but a tap on its middle lands
      // beside the sheet and closes it.
      return element.frame.minY > (bar.exists ? bar.frame.maxY : 0) + 48
        && element.frame.maxY < list.frame.maxY
    }
    while !placed() && steps < 30 {
      list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).press(
        forDuration: 0.05,
        thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)),
        withVelocity: .slow, thenHoldForDuration: 0.2)
      steps += 1
    }
  }
  // Picks something in the "New" menu of the library. Right after the first launch on a slow machine
  // the menu takes seconds to open, or the tap comes before the button listens.
  @MainActor func chooseNew(_ app: XCUIApplication, _ item: String) {
    let choice = app.buttons[item]
    for _ in 0..<2 where !choice.exists {
      app.buttons["New"].tap()
      if choice.waitForExistence(timeout: 10) { break }
    }
    choice.tap()
  }
  // Settings is a sheet: open it from the ⋯ menu of a notebook, use one control, close it.
  @MainActor func changeSetting(_ app: XCUIApplication, _ name: String) {
    app.buttons["More"].tap()
    app.buttons["Settings"].tap()
    let any = app.descendants(matching: .any)[name].firstMatch
    // The first test on a slow machine waits for the sheet far longer than anybody at an iPad does.
    XCTAssertTrue(any.waitForExistence(timeout: 30), name)
    // A switch is turned by its own control, not by the row around it.
    if app.switches[name].exists {
      flip(app.switches[name])
    } else {
      any.tap()
    }
    app.buttons["Done"].tap()
  }
  // Starts the app with an empty storage folder of its own. The system's folder picker is driven only
  // by the test that is about it (`testFolderLibraryManagementDrawingAndPDFNavigation`): it takes long,
  // looks different on each device and does not always answer on a busy machine.
  @MainActor func launchWithFreshStorage(_ app: XCUIApplication) {
    app.launchArguments.append("--ui-test-storage=UITest-\(UUID().uuidString.prefix(8))")
    app.launch()
  }
}
