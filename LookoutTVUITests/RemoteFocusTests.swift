import XCTest

/// Drives the board with the remote. The board has few things to select (the
/// settings button in the corner and the camera tiles), and the remote only
/// moves focus in straight lines, so whether one can be reached from the
/// other depends on where the tiles happen to sit. These tests press the
/// buttons for every camera layout, both when the cameras are there at launch
/// and when HomeKit answers a few seconds later, which is what every launch
/// after the first looks like on a real Apple TV.
final class RemoteFocusTests: XCTestCase {
    private let remote = XCUIRemote.shared

    private func launch(cameras: Int, homeDelay: Double = 0, idleDelay: Double = 0) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LookoutDemo", "-LookoutDemoCameras", "\(cameras)"]
        if homeDelay > 0 {
            app.launchArguments += ["-LookoutDemoHomeDelay", "\(homeDelay)"]
        }
        if idleDelay > 0 {
            app.launchArguments += ["-LookoutDemoIdleDelay", "\(idleDelay)"]
        }
        app.launch()
        XCTAssertTrue(settings(in: app).waitForExistence(timeout: 20), "the board did not appear")
        return app
    }

    private func settings(in app: XCUIApplication) -> XCUIElement {
        app.buttons["settings"]
    }

    private func cameraTiles(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'camera.'"))
    }

    /// The identifier of whatever has focus, or nil when nothing does.
    private func focused(in app: XCUIApplication) -> String? {
        let element = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return element.exists ? element.identifier : nil
    }

    private func waitForFocus(in app: XCUIApplication, where matches: (String) -> Bool, timeout: TimeInterval = 5) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let id = focused(in: app), matches(id) { return id }
            usleep(200_000)
        }
        return focused(in: app)
    }

    private func isCamera(_ id: String) -> Bool { id.hasPrefix("camera.") }

    /// A press returns before the focus animation ends; reading focus in
    /// that moment sees the old item.
    private func settle() { usleep(400_000) }

    /// Presses Up until the settings button has focus; a tile in the second
    /// row needs two presses.
    private func goUpToSettings(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 where focused(in: app) != "settings" {
            remote.press(.up)
            settle()
        }
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings",
                       "Up did not reach the settings button", file: file, line: line)
    }

    // MARK: Cameras there at launch

    func testEveryCameraAndTheSettingsButtonCanBeReached() {
        for count in 1...4 {
            let app = launch(cameras: count)
            XCTAssertEqual(cameraTiles(in: app).count, count)
            let start = waitForFocus(in: app, where: isCamera)
            XCTAssertTrue(start.map(isCamera) ?? false, "\(count) cameras: launch should focus a camera, got \(start ?? "nothing")")

            // Wander over the tiles. Focus must always be on something, and
            // every tile must turn up.
            var visited: Set<String> = [start].compactMap { $0 }.reduce(into: []) { $0.insert($1) }
            for press in [XCUIRemote.Button.right, .down, .left, .down, .right, .up, .left, .up, .right] {
                remote.press(press)
                settle()
                guard let id = focused(in: app) else {
                    XCTFail("\(count) cameras: focus was lost after a press")
                    return
                }
                if isCamera(id) { visited.insert(id) }
                if id == "settings" { remote.press(.down); settle() }
            }
            XCTAssertEqual(visited.count, count, "\(count) cameras: only reached \(visited.sorted())")

            goUpToSettings(in: app)
            remote.press(.down)
            let landed = waitForFocus(in: app, where: isCamera)
            XCTAssertTrue(landed.map(isCamera) ?? false,
                          "\(count) cameras: Down from settings reached \(landed ?? "nothing")")
            app.terminate()
        }
    }

    // MARK: Cameras that arrive after the board

    /// The report this guards against: after quitting and reopening, focus
    /// sat on the settings button and nothing else could take it.
    func testCamerasThatArriveLateCanStillBeReached() {
        for count in 1...4 {
            let app = launch(cameras: count, homeDelay: 3)
            // Nothing else exists yet, so the settings button has focus.
            XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings")
            XCTAssertTrue(cameraTiles(in: app).firstMatch.waitForExistence(timeout: 15), "\(count) cameras never appeared")
            XCTAssertEqual(cameraTiles(in: app).count, count)

            remote.press(.down)
            let landed = waitForFocus(in: app, where: isCamera)
            XCTAssertTrue(landed.map(isCamera) ?? false,
                          "\(count) late cameras: Down from settings reached \(landed ?? "nothing")")
            goUpToSettings(in: app)
            app.terminate()
        }
    }

    // MARK: No cameras

    func testWithNoCamerasTheSettingsButtonKeepsFocusAndOpens() {
        let app = launch(cameras: 0)
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings")
        for press in [XCUIRemote.Button.down, .left, .up, .right] {
            remote.press(press)
            settle()
            XCTAssertEqual(focused(in: app), "settings")
        }
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 5), "Select did not open settings")
        remote.press(.menu)
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings", "focus was lost after closing settings")
    }

    // MARK: Left alone

    /// Once the controls have faded, the first press only brings them back.
    /// They have to keep focus while faded, or that press would go nowhere.
    func testAfterAnIdleSpellTheFirstPressOnlyBringsTheSettingsButtonBack() {
        let app = launch(cameras: 0, idleDelay: 3)
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings")
        sleep(5)
        remote.press(.select)
        XCTAssertFalse(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 1.5), "the waking press opened settings")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 5), "the second press did not open settings")
    }

    func testAfterAnIdleSpellTheFirstPressDoesNotOpenTheCamera() {
        let app = launch(cameras: 2, idleDelay: 3)
        guard let tile = waitForFocus(in: app, where: isCamera), isCamera(tile) else {
            return XCTFail("no camera had focus at launch")
        }
        sleep(5)
        remote.press(.select)
        XCTAssertFalse(app.otherElements["live-camera"].waitForExistence(timeout: 1.5), "the waking press opened the camera")
        XCTAssertEqual(focused(in: app), tile, "focus moved while the controls were hidden")
        remote.press(.select)
        XCTAssertTrue(app.otherElements["live-camera"].waitForExistence(timeout: 5), "the second press did not open the camera")
    }

    // MARK: Left alone in Settings or a camera

    /// The countdown belongs to the board. Time spent in Settings must not
    /// fade the controls behind it or cost a press on the way back.
    func testTimeSpentInSettingsDoesNotCostAPressOnTheBoard() {
        let app = launch(cameras: 0, idleDelay: 3)
        openSettingsWaitAndGoBack(in: app)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 2), "one press did not open settings again")
    }

    func testTimeSpentInACameraDoesNotCostAPressOnTheBoard() {
        let app = launch(cameras: 2, idleDelay: 3)
        guard let tile = waitForFocus(in: app, where: isCamera), isCamera(tile) else {
            return XCTFail("no camera had focus at launch")
        }
        remote.press(.select)
        XCTAssertTrue(app.otherElements["live-camera"].waitForExistence(timeout: 5), "Select did not open the camera")
        sleep(5)
        remote.press(.menu)
        XCTAssertTrue(app.otherElements["live-camera"].waitForNonExistence(timeout: 2), "Back did not close the camera")
        XCTAssertEqual(waitForFocus(in: app) { $0 == tile }, tile, "focus did not come back to the camera")
        remote.press(.select)
        XCTAssertTrue(app.otherElements["live-camera"].waitForExistence(timeout: 2), "one press did not open the camera again")
    }

    /// Back on the board, the countdown starts again from the beginning.
    func testTheControlsStillFadeAfterComingBackFromSettings() {
        let app = launch(cameras: 0, idleDelay: 3)
        openSettingsWaitAndGoBack(in: app)
        sleep(5)
        remote.press(.select)
        XCTAssertFalse(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 1.5), "the waking press opened settings")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 5), "the second press did not open settings")
    }

    private func openSettingsWaitAndGoBack(in app: XCUIApplication) {
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 5), "Select did not open settings")
        sleep(5)
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForNonExistence(timeout: 2), "Back did not close settings")
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings", "focus was lost after closing settings")
    }

    // MARK: Opening and closing

    func testACameraOpensFullScreenAndFocusComesBackToIt() {
        let app = launch(cameras: 2)
        guard let tile = waitForFocus(in: app, where: isCamera), isCamera(tile) else {
            return XCTFail("no camera had focus at launch")
        }
        remote.press(.select)
        XCTAssertTrue(app.otherElements["live-camera"].waitForExistence(timeout: 5), "Select did not open the camera")
        remote.press(.menu)
        XCTAssertEqual(waitForFocus(in: app) { $0 == tile }, tile, "focus did not come back to the camera")

        // And the remote still works afterwards.
        goUpToSettings(in: app)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Lookout Settings"].waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertEqual(waitForFocus(in: app) { $0 == "settings" }, "settings")
    }
}
