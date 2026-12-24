import XCTest

final class GuideUITests: XCTestCase {
  @MainActor
  func testAnimatedDirectionDoesNotCoverCube() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    if app.buttons["editor.home"].waitForExistence(timeout: 2) { tap(app.buttons["editor.home"]) }
    tap(app.buttons["home.practice"])
    tap(app.buttons["editor.validate"])
    tap(app.buttons["solve.consent"])
    XCTAssertTrue(app.buttons["guide.align"].waitForExistence(timeout: 20))
    let diagram = app.descendants(matching: .any)["guide.directionDiagram"].firstMatch
    XCTAssertTrue(diagram.waitForExistence(timeout: 5))
    let animated = app.descendants(matching: .any)["guide.animatedCube"].firstMatch
    let statik = app.descendants(matching: .any)["guide.staticCube"].firstMatch
    XCTAssertTrue(animated.exists && !statik.exists,
      "Unified SceneKit 3D renderer must present when Reduce Motion is off")
    XCTAssertFalse(animated.frame.intersects(diagram.frame))
    let progress = app.staticTexts["guide.progress"].label
    capture(app, name: "Animated guide separate direction before")
    tap(app.buttons["guide.align"])
    // Auto-play may already be running; replay ensures an active animation before pausing.
    tap(app.buttons["guide.replay"])
    if app.buttons["guide.pause"].isEnabled {
      tap(app.buttons["guide.pause"])
    }
    XCTAssertFalse(animated.frame.intersects(diagram.frame))
    XCTAssertEqual(app.staticTexts["guide.progress"].label, progress)
    capture(app, name: "Animated guide separate direction paused")
    tap(app.buttons["practice.exit"])
  }

  @MainActor
  func testGuideRendersSavedLabelChoice() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    if app.buttons["editor.home"].waitForExistence(timeout: 2) { tap(app.buttons["editor.home"]) }
    for visible in [false, true] {
      tap(app.buttons["home.settings"])
      let control = app.switches["settings.labels"]
      XCTAssertTrue(control.waitUntilSettled(), "Labels switch must settle: \(control)")
      let wanted = visible ? "1" : "0"
      if control.value as? String != wanted {
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
      }
      XCTAssertEqual(
        XCTWaiter.wait(
          for: [
            XCTNSPredicateExpectation(
              predicate: NSPredicate(format: "value == %@ AND enabled == true", wanted),
              object: control)
          ], timeout: 10), .completed)
      tap(app.buttons["settings.done"])
      tap(app.buttons["home.practice"])
      tap(app.buttons["editor.validate"])
      tap(app.buttons["solve.consent"])
      XCTAssertTrue(app.buttons["guide.align"].waitForExistence(timeout: 20))
      tap(app.buttons["guide.align"])
      let progress = app.staticTexts["guide.progress"].label
      XCTAssertTrue(app.buttons["guide.acknowledge"].waitForExistence(timeout: 10))
      XCTAssertEqual(app.staticTexts["guide.progress"].label, progress)
      capture(app, name: visible ? "Guide color labels visible" : "Guide color labels hidden")
      tap(app.buttons["practice.exit"])
    }
  }

  @MainActor
  func testPracticeGuideSupportsImmediateAcknowledgementAndStepBack() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    if app.buttons["editor.home"].waitForExistence(timeout: 2) { app.buttons["editor.home"].tap() }
    tap(app.buttons["home.practice"])
    tap(app.buttons["editor.validate"])
    tap(app.buttons["solve.consent"])
    XCTAssertTrue(app.buttons["guide.align"].waitForExistence(timeout: 20))
    tap(app.buttons["guide.align"])
    let progress = app.staticTexts["guide.progress"].label
    XCTAssertTrue(app.buttons["guide.acknowledge"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["guide.acknowledge"].isEnabled,
      "User should be able to acknowledge immediately without waiting for animation to end")
    tap(app.buttons["guide.replay"])
    XCTAssertEqual(app.staticTexts["guide.progress"].label, progress)
    let image = XCTAttachment(screenshot: app.screenshot())
    image.name = "Practice guide active 3D step"
    image.lifetime = .keepAlways
    add(image)
    tap(app.buttons["guide.acknowledge"])
    let advanced = NSPredicate(format: "label != %@", progress)
    XCTAssertEqual(
      XCTWaiter.wait(
        for: [XCTNSPredicateExpectation(predicate: advanced, object: app.staticTexts["guide.progress"])],
        timeout: 10), .completed)
    // Verify Back opens read-only review of Step 1 without rewinding acknowledged progress.
    let step2Progress = app.staticTexts["guide.progress"].label
    tap(app.buttons["guide.back"])
    XCTAssertTrue(app.staticTexts["guide.reviewBanner"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["guide.progress"].label, progress)
    XCTAssertFalse(app.buttons["guide.acknowledge"].exists,
      "Read-only review must never allow acknowledging a previously completed step")
    tap(app.buttons["guide.reviewAfter"])
    XCTAssertTrue(app.staticTexts["Expected after this step"].waitForExistence(timeout: 5))
    tap(app.buttons["guide.returnToCurrent"])
    XCTAssertEqual(
      XCTWaiter.wait(
        for: [
          XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", step2Progress),
            object: app.staticTexts["guide.progress"])
        ], timeout: 10), .completed)
    XCTAssertTrue(app.buttons["guide.acknowledge"].waitForExistence(timeout: 5))
    tap(app.buttons["editor.home"])
    tap(app.buttons["practice.resume"])
    XCTAssertTrue(app.buttons["guide.matchesBefore"].waitForExistence(timeout: 5))
    let resumedProgress = app.staticTexts["guide.progress"].label
    tap(app.buttons["guide.showAfter"])
    XCTAssertEqual(app.staticTexts["guide.progress"].label, resumedProgress)
    XCTAssertTrue(app.staticTexts["Expected after this action"].exists)
    tap(app.buttons["guide.matchesAfter"])
    XCTAssertEqual(
      XCTWaiter.wait(
        for: [
          XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", resumedProgress),
            object: app.staticTexts["guide.progress"])
        ], timeout: 10), .completed)
    tap(app.buttons["practice.exit"])
    XCTAssertTrue(app.buttons["home.practice"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testUncertainGuideCanKeepOrReplaceWithManualInput() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    if app.buttons["editor.home"].waitForExistence(timeout: 2) { tap(app.buttons["editor.home"]) }
    tap(app.buttons["home.practice"])
    tap(app.buttons["editor.validate"])
    tap(app.buttons["solve.consent"])
    XCTAssertTrue(app.buttons["guide.align"].waitForExistence(timeout: 20))
    tap(app.buttons["guide.mismatch"])
    tap(app.buttons["recovery.keep"])
    tap(app.buttons["guide.uncertain"])
    tap(app.buttons["recovery.manual"])
    tap(app.alerts.buttons.matching(identifier: "recovery.cancelReplacement").firstMatch)
    XCTAssertTrue(app.buttons["recovery.keep"].exists)
    capture(app, name: "Recovery retains guide until replacement")
    tap(app.buttons["recovery.manual"])
    tap(app.alerts.buttons.matching(identifier: "recovery.confirmReplacement").firstMatch)
    XCTAssertTrue(app.staticTexts["Assign center colors"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["practice.banner"].exists)
    tap(app.buttons["practice.exit"])
  }

  @MainActor
  func testGuideCompletionRequiresSeparatePhysicalConfirmation() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    if app.buttons["editor.home"].waitForExistence(timeout: 2) { tap(app.buttons["editor.home"]) }
    tap(app.buttons["home.practice"])
    tap(app.buttons["editor.validate"])
    tap(app.buttons["solve.consent"])
    XCTAssertTrue(app.buttons["guide.align"].waitForExistence(timeout: 20))
    tap(app.buttons["guide.align"])
    for _ in 0..<90 {
      if app.buttons["completion.confirmPhysical"].exists { break }
      tap(app.buttons["guide.acknowledge"])
    }
    XCTAssertTrue(app.buttons["completion.confirmPhysical"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["The guide is finished. Check that your cube is solved."].exists)
    XCTAssertFalse(app.staticTexts["You confirmed your cube is solved"].exists)
    let artwork = app.descendants(matching: .any)["completion.artwork"].firstMatch
    XCTAssertTrue(artwork.waitForExistence(timeout: 5))
    XCTAssertGreaterThan(artwork.frame.height, 100)
    let rendered = app.descendants(matching: .any)["completion.renderedCube"].firstMatch
    let statik = app.descendants(matching: .any)["completion.staticCube"].firstMatch
    XCTAssertTrue(rendered.exists && !statik.exists,
      "Unified 3D completion cube must present when Reduce Motion is off")
    capture(app, name: "Expected solved requires physical confirmation")
    tap(app.buttons["editor.home"])
    tap(app.buttons["practice.resume"])
    XCTAssertTrue(app.buttons["completion.confirmPhysical"].exists)
    XCTAssertTrue(artwork.exists)
    XCTAssertFalse(app.staticTexts["You confirmed your cube is solved"].exists)
    tap(app.buttons["completion.confirmPhysical"])
    XCTAssertTrue(app.staticTexts["You confirmed your cube is solved"].waitForExistence(timeout: 10))
    XCTAssertTrue(artwork.exists)
    XCTAssertFalse(app.staticTexts["All six scanned faces are solved."].exists)
    tap(app.buttons["completion.home"])
    tap(app.buttons["practice.resume"])
    XCTAssertTrue(app.staticTexts["You confirmed your cube is solved"].exists)
    tap(app.buttons["practice.exit"])
  }

  @MainActor private func capture(_ app: XCUIApplication, name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor private func tap(_ element: XCUIElement) {
    let ready = NSPredicate(format: "exists == true AND enabled == true")
    let result = XCTWaiter.wait(
      for: [XCTNSPredicateExpectation(predicate: ready, object: element)], timeout: 10)
    let app = XCUIApplication()
    if result == .completed {
      let scroll = app.scrollViews.firstMatch
      for _ in 0..<6 {
        if element.isHittable || !scroll.exists { break }
        if element.frame.midY < scroll.frame.midY { scroll.swipeDown() }
        else { scroll.swipeUp() }
      }
    }
    if result != .completed || !element.isHittable {
      capture(app, name: "Unavailable guide control")
      let hierarchy = XCTAttachment(string: app.debugDescription)
      hierarchy.name = "Unavailable guide control accessibility hierarchy"
      hierarchy.lifetime = .keepAlways
      add(hierarchy)
    }
    XCTAssertEqual(result, .completed, "Guide control must exist and be enabled")
    XCTAssertTrue(element.isHittable, "Guide control must be reachable by scrolling")
    guard result == .completed, element.isHittable else { return }
    element.tap()
  }
}
