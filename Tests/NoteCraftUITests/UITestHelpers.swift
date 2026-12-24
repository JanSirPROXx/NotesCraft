import UIKit
import XCTest

extension XCTestCase {
  // The control of a switch sits at the trailing end of its row; the middle of the row is its label.
  // A busy machine shows the new value a moment after the tap: read right away it is still the old one.
  // A list that still settles takes the tap to stop, so it is tapped a second time, as a person would.
  @MainActor func flip(_ toggle: XCUIElement, at x: Double = 0.93) {
    let before = toggle.value as? String ?? ""
    var result = XCTWaiter.Result.timedOut
    for _ in 0..<2 where result != .completed {
      toggle.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
      let turned = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "value != %@", before), object: toggle)
      result = XCTWaiter().wait(for: [turned], timeout: 10)
    }
    XCTAssertEqual(result, .completed, "the switch did not turn")
  }
  // The settings sheet lists lazily: drag it up in small steps until the control is on screen and
  // clear of the title bar that the list scrolls under. A drag that ends in a hold has no momentum: a
  // swipe can carry the control past the screen again, and then the list takes it away. The finger is in the
  // margin beside the rows: a busy machine can lose the way of a drag, and what is left is a tap, which on a
  // row chose a language and closed the sheet. `onlySeen`: it is
  // not going to be used, so it need not be clear of the edges.
  @MainActor func scrollSheet(_ app: XCUIApplication, to element: XCUIElement, onlySeen: Bool = false) {
    let bar = app.navigationBars["Settings"]
    let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
    var steps = 0
    func placed() -> Bool {
      if onlySeen { return element.exists }
      guard element.exists, element.isHittable else { return false }
      // A row that still sticks out below the sheet counts as hittable, but a tap on its middle lands
      // beside the sheet and closes it.
      return element.frame.minY > (bar.exists ? bar.frame.maxY : 0) + 48
        && element.frame.maxY < list.frame.maxY
    }
    while !placed() && steps < 30 {
      list.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.8)).press(
        forDuration: 0.05,
        thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.62)),
        withVelocity: .slow, thenHoldForDuration: 0.2)
      steps += 1
    }
    // Whatever is tapped next is tapped on a list at rest.
    guard !onlySeen, element.exists else { return }
    for _ in 0..<10 {
      let frame = element.frame
      RunLoop.current.run(until: Date().addingTimeInterval(0.2))
      if element.frame == frame { break }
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
  // Opens the menu inside the ⋯ menu that holds an entry, if it is in one.
  @MainActor func openSubmenu(_ app: XCUIApplication, for item: String) {
    let inserting = [
      "Import PDF", "Photo library", "Take photo", "Scan documents", "Paste ink", "Add signature", "addSignatureMenu",
      "Manage signature",
    ]
    let saving = [
      "Copy page as text", "copyPageTextMenu", "Save notebook as Markdown", "saveMarkdownMenu", "Save as template",
    ]
    let onPage = [
      "Add page to outline", "Remove from outline", "Paper background", "Copy link to this page", "Delete current page",
    ]
    let menus = ["Insert": inserting, "Copy or save as": saving, "Page": onPage]
    guard let menu = menus.first(where: { $0.value.contains(item) })?.key else { return }
    let entry = app.buttons[menu].firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 10), menu)
    entry.tap()
  }
  // Picks something in the ⋯ menu of a notebook. A tap on the button is lost while a sheet is still
  // sliding away or a cold machine stalls: the menu is then opened again.
  @MainActor func chooseMore(_ app: XCUIApplication, _ item: String) {
    let choice = app.buttons[item]
    let settings = app.buttons["Settings"]
    for _ in 0..<2 where !settings.exists {
      app.buttons["More"].tap()
      if settings.waitForExistence(timeout: 10) { break }
    }
    openSubmenu(app, for: item)
    XCTAssertTrue(choice.waitForExistence(timeout: 10), item)
    choice.tap()
  }
  // Settings is a sheet, opened from the ⋯ menu of a notebook or with the gear in the library. The first
  // test on a slow machine waits for it far longer than anybody at an iPad does.
  @MainActor func openSettings(_ app: XCUIApplication, inLibrary: Bool = false) {
    if inLibrary { app.buttons["Settings"].firstMatch.tap() } else { chooseMore(app, "Settings") }
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 30), "Settings opens")
  }
  // Opens Settings, uses one control and closes it.
  @MainActor func changeSetting(_ app: XCUIApplication, _ name: String) {
    openSettings(app)
    let any = app.descendants(matching: .any)[name].firstMatch
    XCTAssertTrue(any.waitForExistence(timeout: 10), name)
    // A switch is turned by its own control, not by the row around it.
    let toggle = app.switches[name]
    if toggle.exists {
      flip(toggle)
    } else {
      any.tap()
    }
    app.buttons["Done"].tap()
    XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: 10), "Settings closes")
  }
  // Starts the app with an empty storage folder of its own. The system's folder picker is driven only
  // by the test that is about it (`testFolderLibraryManagementDrawingAndPDFNavigation`): it takes long,
  // looks different on each device and does not always answer on a busy machine.
  @MainActor func launchWithFreshStorage(_ app: XCUIApplication) {
    app.launchArguments.append("--ui-test-storage=UITest-\(UUID().uuidString.prefix(8))")
    app.launch()
  }
}
