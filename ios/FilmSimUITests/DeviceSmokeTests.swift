import FilmSimCore
import XCTest

/// Takes one photo on a connected iPhone with the exposure compensation changed (#123).
///
/// Run by scripts/device_smoke.sh (`make device-test`), which compares Shots.json before and after
/// on the Mac: one record must be added, with the compensation this test set on the screen. The
/// target comes from the script as `TEST_RUNNER_FILMSIM_EXPOSURE_THIRDS` (xcodebuild drops the
/// prefix), in thirds of a stop; +⅔ when unset. The compensation the phone had before is put back.
@MainActor
final class DeviceSmokeTests: XCTestCase {
    private let app = XCUIApplication()
    /// Camera and photo library permission prompts belong to SpringBoard, not the app.
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Width of one 1/3-stop tick on the camera screen's dial (`ExposureDial.tick`).
    private let tickWidth: CGFloat = 22
    /// Ticks one tap may move. The dial shows about eight on each side of the mark on a 375pt screen.
    private let maxStepsPerTap = 6

    override func setUp() async throws {
        continueAfterFailure = false
        #if targetEnvironment(simulator)
            throw XCTSkip("The simulator has no camera, so the shutter never turns on.")
        #endif
    }

    func testShotRecordsExposureCompensationShownOnScreen() throws {
        let target = try targetThirds()
        app.launch()

        let shutter = app.buttons["shutter"]
        let exposureButton = app.buttons["exposureButton"]
        try waitForShutter(shutter)

        let original = try shownThirds(exposureButton)
        addTeardownBlock { @MainActor in
            // Leave the phone with the compensation it had; a failure here only means it stays changed.
            if self.app.state == .runningForeground, (try? self.shownThirds(exposureButton)) != original {
                try? self.setExposure(toThirds: original, button: exposureButton)
            }
        }

        // Always move the dial, even when the phone already shows the target.
        if original == target {
            try setExposure(
                toThirds: target == ExposureCompensation.dialThirds.last ? target - 1 : target + 1,
                button: exposureButton)
        }
        try setExposure(toThirds: target, button: exposureButton)
        XCTAssertEqual(exposureButton.label, "露出補正 \(label(target))")

        let thumbnail = app.buttons["thumbnail"]
        shutter.tap()
        // `isDeveloping` turns on in the shutter's action and off once the shot is in Shots.json. Do not
        // wait to see it on: on an iPhone 18 Pro Max the shot is saved about a second after the press,
        // before `tap()` returns. Whether a shot was taken at all is for the Mac side to check.
        allowPermissionPrompts()
        XCTAssertTrue(
            thumbnail.waitFor(label: "撮った写真を見る", timeout: 90),
            "the shot was not developed and saved in time")
    }

    private func targetThirds() throws -> Int {
        let raw = ProcessInfo.processInfo.environment["FILMSIM_EXPOSURE_THIRDS"] ?? "2"
        guard let thirds = Int(raw), ExposureCompensation.dialThirds.contains(thirds) else {
            throw SmokeError("FILMSIM_EXPOSURE_THIRDS must be a whole number of thirds from -9 to 9, not \(raw)")
        }
        return thirds
    }

    private func waitForShutter(_ shutter: XCUIElement) throws {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            allowPermissionPrompts()
            if shutter.exists && shutter.isEnabled { return }
            _ = shutter.waitForExistence(timeout: 1)
        }
        XCTFail("the shutter did not turn on within 30 s (camera permission, or no Bayer RAW)")
    }

    /// Taps "Allow" on a camera or photo library prompt, if one is up. After the first run the
    /// answers are kept, so normally there is none.
    private func allowPermissionPrompts() {
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 1) else { return }
        for name in ["許可", "フルアクセスを許可", "OK", "Allow", "Allow Full Access"] {
            let button = alert.buttons[name]
            if button.exists {
                button.tap()
                return
            }
        }
        XCTFail("unexpected system alert: \(alert.label) \(alert.buttons.allElementsBoundByIndex.map(\.label))")
    }

    /// Opens the dial and taps ticks beside the mark until it reads `thirds`, as a person would.
    private func setExposure(toThirds thirds: Int, button: XCUIElement) throws {
        let dial = app.otherElements["exposureDial"]
        for _ in 0..<8 {
            let current = try shownThirds(button)
            if current == thirds { return }
            // The dial closes three seconds after its last change.
            if !dial.exists {
                button.tap()
                XCTAssertTrue(dial.waitForExistence(timeout: 3), "the dial did not open")
            }
            let steps = max(-maxStepsPerTap, min(maxStepsPerTap, thirds - current))
            // The dial element's frame spans the whole tick row, most of it off screen (858pt wide on
            // a 440pt iPhone 18 Pro Max), so its centre is not the mark. The scroll view inside is the
            // visible part, with the mark at its centre.
            let visible = dial.scrollViews.firstMatch.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX + CGFloat(steps) * tickWidth, dy: visible.midY))
                .tap()
            let expected = "露出補正 \(label(current + steps))"
            XCTAssertTrue(
                button.waitFor(label: expected, timeout: 3), "after tapping \(steps) ticks: \(button.label)")
        }
        XCTFail("the dial did not reach \(label(thirds)); it shows \(button.label)")
    }

    /// The value on the exposure button, which reads "露出補正 +⅔".
    private func shownThirds(_ button: XCUIElement) throws -> Int {
        let shown = button.label.replacingOccurrences(of: "露出補正 ", with: "")
        guard let thirds = ExposureCompensation.dialThirds.first(where: { label($0) == shown }) else {
            throw SmokeError("the exposure button reads \(button.label), which is no stop on the dial")
        }
        return thirds
    }

    private func label(_ thirds: Int) -> String {
        ExposureCompensation.label(ExposureCompensation.ev(thirds: thirds))
    }
}

private struct SmokeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

extension XCUIElement {
    /// Waits until the element's accessibility label is `label`.
    @MainActor
    fileprivate func waitFor(label: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
