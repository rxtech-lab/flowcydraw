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
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.23, dy: 0.4))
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
  func testDoubleTapLabel() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-SkipWelcome", "-UITestLibrary", UUID().uuidString]
    app.launch()
    let create = app.buttons["Start Drawing"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 12))
    create.tap()
    XCTAssertTrue(app.buttons["rectangle"].firstMatch.waitForExistence(timeout: 8))
    app.buttons["rectangle"].firstMatch.tap()
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.38))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.58))
    start.press(forDuration: 0.12, thenDragTo: end)
    XCTAssertTrue(app.buttons["drawing-count-1"].waitForExistence(timeout: 5))
    let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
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
