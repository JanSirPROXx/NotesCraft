import XCTest

// What a notebook used for work needs: a signature, a template to start from, a copy that is final.
final class WorkFeaturesUITests: XCTestCase {
  @MainActor private func launch(_ storage: String, _ arguments: [String] = []) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments =
      ["--ui-test-reset-input", "--ui-test-storage=\(storage)-\(UUID().uuidString.prefix(6))"] + arguments
    app.launch()
    return app
  }
  @MainActor private func openNotebook(_ storage: String, _ arguments: [String] = []) -> XCUIApplication {
    let app = launch(storage, arguments)
    // A storage folder that was open before is opened again: the tests only need some storage.
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20), app.debugDescription)
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    XCTAssertTrue(app.descendants(matching: .any)["drawingCanvas"].firstMatch.waitForExistence(timeout: 10))
    return app
  }
  @MainActor private func menu(_ app: XCUIApplication, _ item: String) {
    // On an iPhone the toolbar is wider than the screen and scrolls, with this button at its end.
    let more = app.buttons["More"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 5))
    var turns = 0
    while more.frame.maxX > app.frame.width, turns < 4 {
      app.scrollViews.containing(.button, identifier: "More").firstMatch.swipeLeft()
      turns += 1
    }
    more.tap()
    openSubmenu(app, for: item)
    let button = app.buttons[item].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), item)
    var swipes = 0
    while !button.isHittable, swipes < 6 {
      app.collectionViews.firstMatch.swipeUp(velocity: .slow)
      swipes += 1
    }
    button.tap()
  }
  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  @MainActor func testASignatureIsDrawnOnceAndPlacedOnThePage() throws {
    let app = openNotebook("Sign")
    menu(app, "Manage signature")
    if app.buttons["Delete signature"].waitForExistence(timeout: 3) {
      app.buttons["Delete signature"].tap()
      app.buttons["Delete signature"].firstMatch.tap()
    }
    app.buttons["Done"].firstMatch.tap()
    menu(app, "Add signature")
    let pad = app.descendants(matching: .any)["signaturePad"].firstMatch
    XCTAssertTrue(pad.waitForExistence(timeout: 5))
    let use = app.buttons["Use signature"]
    XCTAssertFalse(use.isEnabled, "nothing is signed yet")
    // Two strokes, the second one downwards, which would close an ordinary sheet.
    pad.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)).press(
      forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
    pad.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.15)).press(
      forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.95)))
    XCTAssertTrue(pad.exists, "a stroke down the pad is ink, not a way to close it")
    keep("signature-pad")
    use.tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 5))
    XCTAssertTrue(
      wait(for: canvas, toSay: "2 strokes"), "both strokes are on the page: \(canvas.value ?? "")")
    keep("signature-placed")
    menu(app, "Manage signature")
    XCTAssertTrue(app.buttons["Replace signature"].waitForExistence(timeout: 5), "it is kept for next time")
    keep("signature-manage")
    app.buttons["Done"].firstMatch.tap()
  }

  @MainActor func testANotebookSavedAsATemplateStartsANewOne() throws {
    let app = openNotebook("Templates")
    menu(app, "Save as template")
    let name = app.textFields["templateName"]
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    keep("template-save")
    name.tap()
    name.typeText(" Visit")
    app.buttons["saveTemplate"].tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 10), "the sheet closes once it is saved")
    app.buttons["Documents"].tap()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 10))
    chooseNew(app, "Notebook")
    let template = app.buttons["yourTemplate"].firstMatch
    XCTAssertTrue(template.waitForExistence(timeout: 10), app.debugDescription)
    keep("template-new-notebook")
    template.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["drawingCanvas"].firstMatch.waitForExistence(timeout: 15),
      "the new notebook opens")
    keep("template-opened")
  }

  @MainActor func testAFinalCopyIsOfferedAndExported() throws {
    let app = openNotebook("Final")
    menu(app, "exportMenu")
    let toggle = app.switches["exportFinalCopy"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    XCTAssertEqual(toggle.value as? String, "0", "off unless it is asked for")
    flip(toggle)
    XCTAssertEqual(toggle.value as? String, "1")
    let searchable = app.switches["exportSearchable"]
    XCTAssertTrue(searchable.exists)
    XCTAssertEqual(searchable.value as? String, "1", "on unless it is switched off")
    keep("export-final-copy")
  }

  @MainActor func testAQuickNoteOpensWithoutADialog() throws {
    let app = openNotebook("Quick")
    app.buttons["Documents"].tap()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 10))
    app.buttons["New"].tap()
    let quick = app.buttons["newQuickNote"]
    XCTAssertTrue(quick.waitForExistence(timeout: 5))
    keep("quick-note-menu")
    quick.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["drawingCanvas"].firstMatch.waitForExistence(timeout: 15), "open for writing")
    keep("quick-note")
  }

  @MainActor func testTheTimerRunsOverThePage() throws {
    let app = openNotebook("Timer")
    menu(app, "timerMenu")
    let toggle = app.buttons["timerToggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["timerReset"].exists, "nothing to put back yet")
    app.buttons["timerClock"].tap()
    let five = app.buttons["5 min"]
    XCTAssertTrue(five.waitForExistence(timeout: 5))
    five.tap()
    toggle.tap()
    XCTAssertTrue(app.buttons["timerReset"].waitForExistence(timeout: 5))
    XCTAssertEqual(toggle.label, "Pause timer")
    keep("timer")
    app.buttons["timerClose"].tap()
    XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
  }

  @MainActor func testTheStrokeCheckIsInSettings() throws {
    try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "only an iPad has a Pencil to check")
    let app = openNotebook("Check")
    menu(app, "Settings")
    let row = app.descendants(matching: .any)["strokesUnaccounted"].firstMatch
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 30), "Settings opens")
    scrollSheet(app, to: row)
    XCTAssertTrue(row.isHittable)
    keep("stroke-check")
  }

  @MainActor func testHandwritingIsExportedFromTheChosenDocuments() throws {
    let app = openNotebook("Samples", ["--ui-test-numbered-notebook"])
    app.buttons["Documents"].tap()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 10))
    openSettings(app, inLibrary: true)
    let link = app.descendants(matching: .any)["exportHandwriting"].firstMatch
    scrollSheet(app, to: link)
    link.tap()
    let start = app.buttons["exportHandwritingStart"]
    XCTAssertTrue(start.waitForExistence(timeout: 5))
    let all = app.buttons["handwritingSelectAll"]
    XCTAssertTrue(all.waitForExistence(timeout: 10))
    XCTAssertFalse(start.isEnabled, "nothing leaves before it is chosen")
    all.tap()
    start.tap()
    let result = app.staticTexts["handwritingExported"]
    XCTAssertTrue(result.waitForExistence(timeout: 20))
    XCTAssertEqual(result.label, "78 strokes on 12 pages")
    XCTAssertTrue(app.descendants(matching: .any)["shareHandwriting"].firstMatch.exists)
    keep("handwriting-export")
  }

  @MainActor func testWritingThatCouldNotBeSavedIsOfferedAndRestored() throws {
    let app = launch("Recovery", ["--ui-test-recovery"])
    let restore = app.buttons["recoveryRestore"].firstMatch
    XCTAssertTrue(restore.waitForExistence(timeout: 20), app.debugDescription)
    keep("recovery")
    restore.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["drawingCanvas"].firstMatch.waitForExistence(timeout: 15),
      "the restored notebook opens")
    XCTAssertTrue(app.staticTexts["Site visit"].firstMatch.exists || app.buttons["Site visit"].firstMatch.exists)
    keep("recovery-restored")
  }

  // The simulator has no Face ID set up, so nobody can unlock here: what is tested is that nothing of
  // the notes is shown or can be reached, and that the app does not ask in a loop.
  @MainActor func testTheAppLockCoversTheNotesFromTheStart() throws {
    let app = launch("Lock", ["--ui-test-lock", "-appLockEnabled", "YES"])
    let title = app.staticTexts["NotesCraft is locked"].firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 20), app.debugDescription)
    keep("app-lock")
    XCTAssertFalse(app.buttons["New"].isHittable, "the library is under the cover")
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(title.waitForExistence(timeout: 10), "still locked after a return")
  }

  @MainActor private func wait(for element: XCUIElement, toSay text: String) -> Bool {
    let said = NSPredicate { _, _ in (element.value as? String)?.contains(text) == true }
    return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: said, object: nil)], timeout: 8)
      == .completed
  }
}
