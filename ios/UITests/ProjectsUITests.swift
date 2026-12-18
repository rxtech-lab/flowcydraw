import XCTest

@MainActor final class ProjectsUITests: XCTestCase {
  func testPropertiesPresentation() {
    let app = XCUIApplication()
    app.launchArguments = [
      "-AppleLanguages", "(en)", "-SkipWelcome", "-UITestLibrary", UUID().uuidString,
    ]
    let isPad = UIDevice.current.userInterfaceIdiom == .pad
    if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if isPad { XCUIDevice.shared.orientation = .portrait } }
    app.launch()
    let create = app.buttons["Start Drawing"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 12))
    create.tap()
    let properties = app.buttons["Properties"].firstMatch
    XCTAssertTrue(properties.waitForExistence(timeout: 8))
    properties.tap()
    let sheet = app.navigationBars["Properties"]
    let hide = app.buttons["Hide Properties"]
    if isPad {
      XCTAssertTrue(hide.waitForExistence(timeout: 3))
      app.buttons["rectangle"].tap()
      let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.36))
      let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.65))
      start.press(forDuration: 0.12, thenDragTo: end)
      XCTAssertTrue(app.buttons["drawing-count-1"].waitForExistence(timeout: 4))
      hide.tap()
      XCTAssertTrue(hide.waitForNonExistence(timeout: 3))
      let canvas = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
      canvas.rightClick()
      XCTAssertTrue(hide.waitForExistence(timeout: 3))
      XCTAssertLessThan(hide.frame.maxX, app.frame.midX)
      XCTAssertFalse(sheet.exists)
    } else {
      XCTAssertTrue(sheet.waitForExistence(timeout: 3))
      XCTAssertFalse(hide.exists)
    }
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = isPad ? "iPadProperties" : "iPhoneProperties"
    shot.lifetime = .keepAlways
    add(shot)
  }

  func testSelectionProperties() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
    let app = XCUIApplication()
    app.launchArguments = [
      "-AppleLanguages", "(en)", "-SkipWelcome", "-UITestLibrary", UUID().uuidString,
    ]
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    app.launch()
    let create = app.buttons["Start Drawing"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 12))
    create.tap()
    let rectangle = app.buttons["rectangle"]
    XCTAssertTrue(rectangle.waitForExistence(timeout: 8))
    rectangle.tap()
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.36))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.65))
    start.press(forDuration: 0.12, thenDragTo: end)
    XCTAssertTrue(app.buttons["drawing-count-1"].waitForExistence(timeout: 4))
    for label in ["Stroke #2368CC", "Fill #A5D8FF", "3 pt"] {
      let button = app.buttons[label]
      XCTAssertTrue(button.isHittable)
      button.tap()
      XCTAssertTrue(button.isSelected)
    }
    XCTAssertTrue(app.buttons["Rotate"].isHittable)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "SelectedShapeProperties"
    shot.lifetime = .keepAlways
    add(shot)
    app.buttons["Duplicate"].tap()
    XCTAssertTrue(app.buttons["drawing-count-2"].waitForExistence(timeout: 4))
    app.buttons["Delete"].tap()
    XCTAssertTrue(app.buttons["drawing-count-1"].waitForExistence(timeout: 4))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["Fill #A5D8FF"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Fill #A5D8FF"].isSelected)
  }

  func testWelcomeAndFloatingInspector() async throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
    let app = XCUIApplication()
    app.launchArguments = [
      "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
      "-welcomed", "NO", "-UITestLibrary", UUID().uuidString,
    ]
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    app.launch()
    XCTAssertTrue(app.staticTexts["从一个想法开始"].waitForExistence(timeout: 12))
    XCTAssertFalse(app.buttons["暂停"].exists)
    try await assertAnimationSettles(app)
    XCTAssertFalse(app.buttons["播放"].exists)
    let first = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    first.name = "WelcomeChinese"
    first.lifetime = .keepAlways
    add(first)
    for title in ["随时随地，动手画", "用一句话生成流程图", "一起画"] {
      let next = app.buttons["welcome-next"]
      XCTAssertTrue(next.waitForExistence(timeout: 3))
      XCTAssertEqual(next.label, "下一步")
      next.tap()
      XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 3))
      if title == "用一句话生成流程图" {
        try await assertAnimationSettles(app)
        XCTAssertFalse(app.buttons["播放"].exists)
        let diagram = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        diagram.name = "WelcomeDiagram"
        diagram.lifetime = .keepAlways
        add(diagram)
      }
    }
    XCTAssertTrue(app.staticTexts["一起画"].waitForExistence(timeout: 3))
    app.buttons["welcome-start"].tap()
    let rectangle = app.buttons["rectangle"]
    XCTAssertTrue(rectangle.waitForExistence(timeout: 8))
    rectangle.tap()
    let grid = app.switches["吸附到网格"].firstMatch
    XCTAssertTrue(grid.waitForExistence(timeout: 4))
    XCTAssertLessThan(grid.frame.maxX, app.frame.midX)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "FloatingProperties"
    shot.lifetime = .keepAlways
    add(shot)
    app.buttons["收起属性"].tap()
    XCTAssertTrue(grid.waitForNonExistence(timeout: 3))
    app.buttons["属性"].tap()
    XCTAssertTrue(grid.waitForExistence(timeout: 3))
  }

  private func assertAnimationSettles(_ app: XCUIApplication) async throws {
    let initial = app.screenshot().pngRepresentation
    var previous = initial
    for _ in 0..<12 {
      try await Task.sleep(for: .seconds(1))
      let current = app.screenshot().pngRepresentation
      if current != initial && previous == current { return }
      previous = current
    }
    XCTFail("Expected the welcome animation to advance and hold its final frame")
  }

  func testDrawAndReopen() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-SkipWelcome", "-UITestLibrary", UUID().uuidString]
    app.launch()
    let create = app.buttons["Start Drawing"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 12))
    create.tap()
    let rectangle = app.buttons["rectangle"].firstMatch
    XCTAssertTrue(rectangle.waitForExistence(timeout: 8))
    rectangle.tap()
    // Start to the right of the floating Properties panel on iPad.
    let left: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 0.42 : 0.23
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: left, dy: 0.4))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.73, dy: 0.61))
    start.press(forDuration: 0.12, thenDragTo: end)
    let saved = app.descendants(matching: .any)["drawing-count-1"].firstMatch
    XCTAssertTrue(saved.waitForExistence(timeout: 5))
    let back = app.buttons["Projects"].firstMatch
    back.tap()
    XCTAssertTrue(app.staticTexts["Recently Modified by You"].waitForExistence(timeout: 10))
    app.terminate()
    app.launch()
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Untitled scene'"))
      .firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    card.tap()
    XCTAssertTrue(saved.waitForExistence(timeout: 10))
    let image = XCTAttachment(screenshot: app.screenshot())
    image.lifetime = .keepAlways
    add(image)
  }

  func testEditorNavigation() {
    let app = XCUIApplication()
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    if pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if pad { XCUIDevice.shared.orientation = .portrait } }
    app.launchArguments = [
      "-AppleLanguages", "(en)", "-Review", "-Canvas", pad ? "-ReviewLight" : "-ReviewDark",
    ]
    app.launch()
    let file = app.buttons["drawing-file-menu"].firstMatch
    XCTAssertTrue(file.waitForExistence(timeout: 12))
    let back = app.buttons["Projects"].firstMatch
    let agent = app.buttons["Agent"].firstMatch
    let share = app.buttons["Share"].firstMatch
    for control in [back, file, agent, share] {
      XCTAssertTrue(control.isHittable)
    }
    XCTAssertLessThanOrEqual(back.frame.maxX, file.frame.minX)
    XCTAssertLessThanOrEqual(file.frame.maxX, agent.frame.minX)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = pad ? "iPadCanvas" : "iPhoneCanvas"
    shot.lifetime = .keepAlways
    add(shot)

    file.tap()
    let styles = app.buttons["Drawing Styles"].firstMatch
    XCTAssertTrue(styles.waitForExistence(timeout: 4))
    let menu = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    menu.name = pad ? "iPadFileMenu" : "iPhoneFileMenu"
    menu.lifetime = .keepAlways
    add(menu)
    styles.tap()
    XCTAssertTrue(app.buttons["New Style"].waitForExistence(timeout: 4))
    app.buttons["Done"].firstMatch.tap()
    share.tap()
    XCTAssertTrue(app.buttons["Start Live Collaboration"].waitForExistence(timeout: 4))
    let shareSheet = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shareSheet.name = pad ? "iPadShare" : "iPhoneShare"
    shareSheet.lifetime = .keepAlways
    add(shareSheet)
    app.buttons["Done"].firstMatch.tap()
    agent.tap()
    XCTAssertTrue(app.staticTexts["What would you like to draw?"].waitForExistence(timeout: 6))
  }

  func testAgentPresentation() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-Review", "-Canvas", "-Agent"]
    app.launch()
    let intro = app.staticTexts["What would you like to draw?"].firstMatch
    XCTAssertTrue(intro.waitForExistence(timeout: 12))
    let isPad = app.frame.width > 700
    if isPad {
      XCUIDevice.shared.orientation = .landscapeLeft
      defer { XCUIDevice.shared.orientation = .portrait }
      XCTAssertTrue(app.buttons["rectangle"].firstMatch.waitForExistence(timeout: 6))
      XCTAssertTrue(app.frame.width > app.frame.height)
      XCTAssertGreaterThan(intro.frame.midX, app.frame.midX)
      XCTAssertLessThanOrEqual(intro.frame.maxX, app.frame.maxX)
      let screen = XCUIScreen.main.screenshot()
      let shot = XCTAttachment(screenshot: screen)
      shot.name = "LandscapeAgent"
      shot.lifetime = .keepAlways
      add(shot)
    } else {
      XCTAssertGreaterThan(intro.frame.midY, app.frame.midY)
    }
  }

  func testAgentModelMenu() {
    let app = XCUIApplication()
    app.launchArguments = ["-Review", "-Canvas", "-Agent"]
    app.launch()
    let button = app.buttons["drawing-model-picker"].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 12))
    button.tap()
    let provider = app.buttons["drawing-provider"].firstMatch
    XCTAssertTrue(provider.waitForExistence(timeout: 5))
    provider.tap()
    let flowcy = app.buttons["Flowcy"].firstMatch
    XCTAssertTrue(flowcy.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Local"].exists)
    flowcy.tap()
    let selected = app.buttons["drawing-model-picker"].firstMatch
    XCTAssertTrue(selected.waitForExistence(timeout: 5))
    XCTAssertTrue(selected.label.contains("Flowcy"))
  }
}

extension ProjectsUITests {
  func testTextBoxGestures() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-AppleLanguages", "(en)", "-SkipWelcome", "-UITestLibrary", UUID().uuidString]
    app.launch()
    let create = app.buttons["Start Drawing"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 12))
    create.tap()
    let tool = app.buttons["text"].firstMatch
    XCTAssertTrue(tool.waitForExistence(timeout: 8))
    if !tool.isHittable { app.buttons["rectangle"].firstMatch.swipeLeft() }
    tool.tap()
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: pad ? 0.45 : 0.16, dy: 0.42))
    let end = start.withOffset(CGVector(dx: 218, dy: 0))
    start.press(forDuration: 0.12, thenDragTo: end)
    let input = app.textViews.firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 4))
    let onboarding = app.buttons["Continue"].firstMatch
    if onboarding.waitForExistence(timeout: 2) { onboarding.tap() }
    let text = "Hello world from the drawing board"
    input.typeText(text)
    XCTAssertEqual(input.frame.width, 228, accuracy: 8)
    func capture(_ name: String) {
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = name
      shot.lifetime = .keepAlways
      add(shot)
    }
    capture("TextEditing")
    app.buttons["finish-label"].firstMatch.tap()
    XCTAssertTrue(app.buttons["drawing-count-1"].waitForExistence(timeout: 5))
    capture("TextBox")
    let side = end.withOffset(CGVector(dx: 6, dy: 25))
    side.press(forDuration: 0.12, thenDragTo: side.withOffset(CGVector(dx: -80, dy: 0)))
    capture("TextWrapped")
    let corner = end.withOffset(CGVector(dx: -74, dy: -6))
    corner.press(forDuration: 0.12, thenDragTo: corner.withOffset(CGVector(dx: 80, dy: -36)))
    capture("TextScaled")
    let rotation = start.withOffset(CGVector(dx: 109, dy: -74))
    rotation.press(forDuration: 0.12, thenDragTo: rotation.withOffset(CGVector(dx: -36, dy: 8)))
    capture("TextRotated")
    // This point falls inside the tilted text, below the original horizontal box.
    start.withOffset(CGVector(dx: 55, dy: 90)).doubleTap()
    XCTAssertTrue(input.waitForExistence(timeout: 4))
    XCTAssertEqual(input.value as? String, text)
    XCTAssertEqual(input.frame.width, 228, accuracy: 10)
    let unbroken = "Hello world\nABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    input.typeText(unbroken)
    capture("TextLongEditing")
    app.buttons["finish-label"].firstMatch.tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 4))
    capture("TextLong")
  }

  func testDoubleTapLabel() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-SkipWelcome", "-UITestLibrary", UUID().uuidString]
    app.launch()
    let create = app.buttons["Start Drawing"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 12))
    create.tap()
    XCTAssertTrue(app.buttons["rectangle"].firstMatch.waitForExistence(timeout: 8))
    app.buttons["rectangle"].firstMatch.tap()
    let left: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 0.42 : 0.2
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: left, dy: 0.38))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.58))
    start.press(forDuration: 0.12, thenDragTo: end)
    XCTAssertTrue(app.buttons["drawing-count-1"].waitForExistence(timeout: 5))
    let point = app.coordinate(withNormalizedOffset: CGVector(dx: (left + 0.8) / 2, dy: 0.48))
    point.doubleTap()
    let input = app.textViews.firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 4))
    XCTAssertFalse(app.navigationBars["Properties"].exists)
    let onboarding = app.buttons["Continue"].firstMatch
    if onboarding.waitForExistence(timeout: 2) { onboarding.tap() }
    input.typeText("Review")
    app.buttons["finish-label"].firstMatch.tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 4))
    point.doubleTap()
    XCTAssertTrue(input.waitForExistence(timeout: 4))
    XCTAssertEqual(input.value as? String, "Review")
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "DoubleTapLabel"
    shot.lifetime = .keepAlways
    add(shot)
    input.typeText("Approved\nToday")
    app.buttons["finish-label"].firstMatch.tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 4))
    point.doubleTap()
    XCTAssertTrue(input.waitForExistence(timeout: 4))
    XCTAssertEqual(input.value as? String, "Approved\nToday")
    app.buttons["finish-label"].firstMatch.tap()
    XCTAssertTrue(app.buttons["drawing-count-2"].waitForExistence(timeout: 5))
    let result = XCTAttachment(screenshot: app.screenshot())
    result.name = "SavedShapeLabel"
    result.lifetime = .keepAlways
    add(result)
  }
}

extension ProjectsUITests {
  func testLiveRoomApprovalInDrawing() {
    let app = XCUIApplication()
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    if pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if pad { XCUIDevice.shared.orientation = .portrait } }
    app.launchArguments = ["-AppleLanguages", "(en)", "-Review", "-Canvas", "-ReviewRequest"]
    app.launch()

    func capture(_ name: String) {
      let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      shot.name = (pad ? "iPad" : "iPhone") + name
      shot.lifetime = .keepAlways
      add(shot)
    }
    let review = app.buttons["review-request"].firstMatch
    XCTAssertTrue(review.waitForExistence(timeout: 12))
    XCTAssertTrue(app.staticTexts["Jake"].firstMatch.exists)
    let draw = app.buttons["rectangle"].firstMatch
    XCTAssertTrue(draw.isHittable)
    capture("Request")
    review.tap()
    let approve = app.buttons["Allow Editing"].firstMatch
    XCTAssertTrue(approve.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["View Only"].firstMatch.exists)
    XCTAssertTrue(app.buttons["Decline"].firstMatch.exists)
    capture("Approval")
    approve.tap()
    XCTAssertTrue(review.waitForNonExistence(timeout: 5))
    XCTAssertTrue(draw.isHittable)
    app.buttons["Room members"].firstMatch.tap()
    app.buttons["Create Invitation"].firstMatch.tap()
    XCTAssertTrue(app.buttons["copy-invitation"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["share-invitation"].isHittable)
    capture("Invite")
  }

  func testAddToCollection() {
    let app = XCUIApplication()
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    if pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if pad { XCUIDevice.shared.orientation = .portrait } }
    app.launchArguments = [
      "-AppleLanguages", "(en)", "-Review", "-ReviewCloud", "-ReviewAddCollection",
    ]
    app.launch()
    let current = app.buttons["collection-option-Product design"]
    let sketches = app.buttons["collection-option-Sketches"]
    let save = app.buttons["picker-save"]
    XCTAssertTrue(current.waitForExistence(timeout: 12))
    XCTAssertTrue(current.isSelected)
    XCTAssertFalse(save.isEnabled)
    sketches.tap()
    XCTAssertTrue(sketches.isSelected)
    XCTAssertTrue(save.isEnabled)
    let new = app.buttons["picker-new"]
    new.tap()
    let name = app.textFields["collection-name"]
    XCTAssertTrue(name.waitForExistence(timeout: 4))
    app.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(sketches.waitForExistence(timeout: 4))
    XCTAssertTrue(sketches.isSelected)
    app.buttons["collection-option-Roadmaps"].tap()
    XCTAssertTrue(app.staticTexts["Local drawings will move to iCloud Drive. External files will be copied."].waitForExistence(timeout: 3))
    save.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 5))
    if !pad { app.tabBars.buttons["Collections"].tap() }
    let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Roadmaps'")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    XCTAssertTrue(row.label.contains("1"), row.label)
  }

  func testCollectionSidebar() throws {
    let app = XCUIApplication()
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    if pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if pad { XCUIDevice.shared.orientation = .portrait } }
    app.launchArguments = ["-AppleLanguages", "(en)", "-Review", "-ReviewCloud"]
    app.launch()
    if !pad {
      let tab = app.tabBars.buttons["Collections"]
      XCTAssertTrue(tab.waitForExistence(timeout: 12))
      tab.tap()
    }

    func capture(_ name: String) {
      let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      shot.name = (pad ? "iPad" : "iPhone") + name
      shot.lifetime = .keepAlways
      add(shot)
    }
    let new = app.buttons["new-collection"].firstMatch
    XCTAssertTrue(new.waitForExistence(timeout: 10))
    if !new.isHittable { app.buttons["Join Room"].firstMatch.swipeUp() }
    capture("Sidebar")
    new.tap()
    let field = app.textFields["collection-name"]
    let save = app.buttons["collection-save"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertFalse(save.isEnabled)
    field.typeText("   ")
    XCTAssertFalse(save.isEnabled)
    app.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    new.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.typeText("Sketches")
    XCTAssertTrue(save.isEnabled)
    let sync = app.switches["collection-sync"].firstMatch
    XCTAssertTrue(sync.waitForExistence(timeout: 5))
    XCTAssertTrue(sync.isEnabled)
    sync.tap()
    capture("NewCollection")
    sync.tap()
    save.tap()
    let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sketches'")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 6))
    row.tap()
    XCTAssertTrue(app.navigationBars["Sketches"].waitForExistence(timeout: 5))
    let more = app.buttons["More"].firstMatch
    more.tap()
    let move = app.buttons["Move to iCloud"].firstMatch
    XCTAssertTrue(move.waitForExistence(timeout: 5))
    move.tap()
    XCTAssertTrue(save.waitForExistence(timeout: 5))
    XCTAssertTrue(save.isEnabled)
    save.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 5))
    more.tap()
    XCTAssertTrue(app.buttons["Refresh"].waitForExistence(timeout: 5))
    XCTAssertFalse(move.exists)
  }

  func testAccountAndJoinRoom() throws {
    let app = XCUIApplication()
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    if pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if pad { XCUIDevice.shared.orientation = .portrait } }
    app.launchArguments = ["-AppleLanguages", "(en)", "-Review", "-UITestLibrary", UUID().uuidString]
    app.launch()
    if !pad {
      let collections = app.tabBars.buttons["Collections"]
      XCTAssertTrue(collections.waitForExistence(timeout: 12))
      collections.tap()
    }
    func capture(_ name: String) {
      let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      shot.name = (pad ? "iPad" : "iPhone") + name
      shot.lifetime = .keepAlways
      add(shot)
    }
    let account = app.buttons["sidebar-account"].firstMatch
    XCTAssertTrue(account.waitForExistence(timeout: 10))
    XCTAssertTrue(account.isHittable)
    XCTAssertGreaterThan(account.frame.midY, app.frame.height * 0.75)
    capture("Account")
    account.tap()
    let mode = app.buttons["auth-mode-picker"]
    XCTAssertTrue(mode.waitForExistence(timeout: 8))
    let close = app.buttons["sheet-close"].firstMatch
    XCTAssertTrue(close.isHittable)
    XCTAssertGreaterThan(close.frame.midX, app.frame.midX)
    XCTAssertLessThan(close.frame.midY, app.frame.midY)
    // The live provider schema can be unavailable on offline CI workers.
    let password = app.buttons["sign-in-button"]
    if password.waitForExistence(timeout: 8) {
      capture("SignIn")
      password.tap()
      XCTAssertTrue(app.buttons["back-to-methods-button"].waitForExistence(timeout: 5))
      XCTAssertTrue(app.secureTextFields.firstMatch.exists)
    }
    close.tap()
    let room = app.buttons["Join Room"].firstMatch
    XCTAssertTrue(room.waitForExistence(timeout: 5))
    room.tap()
    let field = app.textFields["invitation-link"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    let submit = app.buttons["join-submit"]
    XCTAssertFalse(submit.isEnabled)
    XCTAssertTrue(close.isHittable)
    XCTAssertGreaterThan(close.frame.midX, field.frame.midX)
    XCTAssertLessThan(close.frame.maxY, field.frame.minY)
    capture("JoinRoom")
    field.tap()
    field.typeText("https://example.com/r/no")
    XCTAssertTrue(app.staticTexts["Enter a valid FlowcyDraw invitation link."].exists)
    XCTAssertFalse(submit.isEnabled)
    app.buttons["Clear link"].tap()
    field.typeText("https://draw.flowcy.app/r/abcDEF1234567890abcDEF1234567890")
    XCTAssertTrue(submit.isEnabled)
    XCTAssertEqual(submit.label, "Sign In to Join")
    submit.tap()
    XCTAssertTrue(mode.waitForExistence(timeout: 6))
    close.tap()
    XCTAssertTrue(account.waitForExistence(timeout: 5))
    let footerY = account.frame.midY
    app.buttons["Join Room"].firstMatch.swipeUp()
    XCTAssertTrue(account.isHittable)
    XCTAssertEqual(account.frame.midY, footerY, accuracy: 2)
  }
}
