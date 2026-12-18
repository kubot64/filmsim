import FilmSimCore
import XCTest

/// Checks on a connected iPhone that need its cameras (#123, #45). Run by scripts/device_smoke.sh
/// (`make device-test`), which checks on the Mac what the shots left behind:
///
/// - `testFrontCameraShot` takes one photo with the front camera.
/// - `testShotRecordsExposureCompensationShownOnScreen` takes one with the back camera and the
///   exposure compensation changed. Its record in Shots.json must have the compensation set here.
///   The target comes from the script as `TEST_RUNNER_FILMSIM_EXPOSURE_THIRDS` (xcodebuild drops
///   the prefix), in thirds of a stop; +⅔ when unset. The compensation the phone had is put back.
/// - `testTappingADarkSpotBrightensThePicture` takes none.
///
/// XCTest runs them in that (alphabetical) order, so the front shot's record comes first. Shots keep
/// their files for the Mac with the iPhone's own photo beside them (Settings → 開発用), so the script
/// can check that each photo is turned like the iPhone's.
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

    func testFrontCameraShot() throws {
        launchKeepingCaptures()
        let shutter = app.buttons["shutter"]
        try waitForShutter(shutter)
        try switchCamera(toFront: true)
        let thumbnail = app.buttons["thumbnail"]
        shutter.tap()
        allowPermissionPrompts()
        XCTAssertTrue(
            thumbnail.waitFor(label: "撮った写真を見る", timeout: 90),
            "the shot was not developed and saved in time")
    }

    func testShotRecordsExposureCompensationShownOnScreen() throws {
        let target = try targetThirds()
        launchKeepingCaptures()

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

    /// Metering a dark spot must brighten the picture more than metering a bright one, with both
    /// cameras. The front camera's frames come turned, and a wrong mapping metered somewhere else (#45).
    /// Measured on screenshots, so it needs a scene with dark and bright parts in view.
    func testTappingADarkSpotBrightensThePicture() throws {
        app.launch()
        let shutter = app.buttons["shutter"]
        try waitForShutter(shutter)
        for front in [false, true] {
            try switchCamera(toFront: front)
            try checkMetering(front ? "front" : "back")
        }
    }

    /// Debug settings for this launch only: the photos also go into the app's folder for the Mac,
    /// with the iPhone's own photo beside each (`AppPreferences`).
    private func launchKeepingCaptures() {
        app.launchArguments += ["-keepCapturesForMac", "YES", "-saveIPhonePhoto", "YES"]
        app.launch()
    }

    private func switchCamera(toFront front: Bool) throws {
        let button = app.buttons["switchCamera"]
        let wanted = front ? "背面カメラに切り替える" : "前面カメラに切り替える"
        guard button.label != wanted else { return }
        XCTAssertTrue(button.exists, "no camera switch: the phone has no front camera?")
        button.tap()
        XCTAssertTrue(button.waitFor(label: wanted, timeout: 10), "the camera did not switch")
        try waitForShutter(app.buttons["shutter"])
    }

    /// Cells of the preview, as fractions of the screen, clear of the top bar and the controls.
    private let meteringCells: [CGPoint] = (0..<4).flatMap { row in
        (0..<3).map { col in CGPoint(x: 0.2 + Double(col) * 0.3, y: 0.16 + Double(row) * 0.15) }
    }

    private func checkMetering(_ camera: String) throws {
        // From the same start each time: metered at the centre, with exposure settled.
        tap(CGPoint(x: 0.5, y: 0.41))
        sleep(2)
        let before = cellLuma(screenshot(named: "\(camera) metered at the centre"))
        let darkest = meteringCells[before.indices.min { before[$0] < before[$1] }!]
        let brightest = meteringCells[before.indices.max { before[$0] < before[$1] }!]
        guard before.max()! - before.min()! > 30 else {
            throw XCTSkip("the \(camera) camera sees too flat a scene to meter (cells \(before.map(Int.init)))")
        }
        tap(darkest)
        sleep(2)
        let afterDark = mean(cellLuma(screenshot(named: "\(camera) metered at the darkest cell")))
        tap(brightest)
        sleep(2)
        let afterBright = mean(cellLuma(screenshot(named: "\(camera) metered at the brightest cell")))
        // Measured 109 against 81 with the front camera, and 102 against 116 before the fix (#45).
        XCTAssertGreaterThan(
            afterDark, afterBright + 5,
            "\(camera): metering the darkest cell \(darkest) should brighten the picture more than the brightest "
                + "\(brightest); cells before \(before.map(Int.init))")
    }

    private func tap(_ point: CGPoint) {
        app.coordinate(withNormalizedOffset: CGVector(dx: point.x, dy: point.y)).tap()
    }

    /// Also attached to the result, which keeps it only when the test fails.
    private func screenshot(named name: String) -> CGImage {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        add(attachment)
        return shot.image.cgImage!
    }

    /// Mean luma (0–255) of a patch around each cell, on a screenshot scaled down to 90×195.
    private func cellLuma(_ image: CGImage) -> [Double] {
        let w = 90
        let h = 195
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return meteringCells.map { cell in
            // The bitmap's first row is the image's top row, so y counts from the top like the tap.
            let cx = Int(cell.x * Double(w))
            let cy = Int(cell.y * Double(h))
            var sum = 0.0
            var count = 0.0
            for y in max(0, cy - 10)..<min(h, cy + 10) {
                for x in max(0, cx - 12)..<min(w, cx + 12) {
                    let i = (y * w + x) * 4
                    sum += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
                    count += 1
                }
            }
            return sum / count
        }
    }

    private func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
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
