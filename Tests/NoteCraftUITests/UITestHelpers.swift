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
  // Settings is a sheet: open it from the ⋯ menu of a notebook, use one control, close it.
  @MainActor func changeSetting(_ app: XCUIApplication, _ name: String) {
    app.buttons["More"].tap()
    app.buttons["Settings"].tap()
    let any = app.descendants(matching: .any)[name].firstMatch
    XCTAssertTrue(any.waitForExistence(timeout: 5), name)
    // A switch is turned by its own control, not by the row around it.
    if app.switches[name].exists {
      flip(app.switches[name])
    } else {
      any.tap()
    }
    app.buttons["Done"].tap()
  }
  @MainActor func chooseFreshStorageFolder(_ app: XCUIApplication, folderName: String? = nil) {
    XCTAssertTrue(app.buttons["chooseStorageFolder"].waitForExistence(timeout: 10))
    app.buttons["chooseStorageFolder"].tap()
    if UIDevice.current.userInterfaceIdiom == .pad {
      let localStorage = app.cells["DOC.sidebar.item.On My iPad"]
      if !localStorage.waitForExistence(timeout: 15) {
        let browse = app.buttons["Browse"].firstMatch
        if browse.exists { browse.tap() }
      }
      XCTAssertTrue(localStorage.waitForExistence(timeout: 30), app.debugDescription)
      localStorage.tap()
      app.buttons["New Folder"].tap()
    } else {
      // The iPhone's picker has no sidebar. It opens on Recents (or where it was last left); the
      // Browse tab, or the back button that is called Browse, leads to the list of places.
      let browse = app.buttons["Browse"].firstMatch
      XCTAssertTrue(browse.waitForExistence(timeout: 15), app.debugDescription)
      browse.tap()
      let local = app.staticTexts["On My iPhone"].firstMatch
      XCTAssertTrue(local.waitForExistence(timeout: 15), app.debugDescription)
      local.tap()
      let more = app.buttons["OverflowBarButtonItem"]
      XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription)
      more.tap()
      app.buttons["New Folder"].tap()
    }
    let field = app.textViews["DOC.inlineRenameField"]
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    let folderName = folderName ?? "NoteCraft Test " + UUID().uuidString.prefix(8)
    field.typeText(
      String(
        repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count)
        + folderName + "\n")
    // The return key already ends editing; tapping the keyboard's hide button raced with it
    // closing. Waiting for Open to become hittable below covers a keyboard that stays up.
    let open = app.buttons["Open"]
    // A fresh expectation per wait: one that has timed out cannot be waited on again.
    func tappable() -> XCTNSPredicateExpectation {
      XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: open)
    }
    // On a freshly erased simulator the typed return does not always end the rename; the keyboard's
    // own Done key does.
    if XCTWaiter.wait(for: [tappable()], timeout: 4) != .completed {
      let done = app.keyboards.buttons["Done"].firstMatch
      if done.exists { done.tap() }
    }
    XCTAssertEqual(
      XCTWaiter.wait(for: [tappable()], timeout: 20), .completed, app.debugDescription)
    open.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }
}
