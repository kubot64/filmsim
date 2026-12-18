import XCTest

@testable import FilmSimCore

final class SessionLifecycleTests: XCTestCase {
    func testStartsAfterInitialConfigurationWhenVisibleAndActive() {
        var lifecycle = SessionLifecycle()
        XCTAssertEqual(lifecycle.viewAppeared(isAppActive: true), .none)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)
        XCTAssertTrue(lifecycle.shouldRun)
    }

    /// Moving to the background while configuration is in flight must leave the session stopped
    /// once configuration finishes, and resume only when the app becomes active again.
    func testStaysStoppedWhenBackgroundedDuringConfiguration() {
        var lifecycle = SessionLifecycle()
        XCTAssertEqual(lifecycle.viewAppeared(isAppActive: true), .none)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: false), .stopSession)
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .none)
        XCTAssertFalse(lifecycle.shouldRun)

        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: true), .startSession)
        XCTAssertTrue(lifecycle.shouldRun)
    }

    func testStaysStoppedWhenViewDisappearsDuringConfiguration() {
        var lifecycle = SessionLifecycle()
        XCTAssertEqual(lifecycle.viewAppeared(isAppActive: true), .none)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.viewDisappeared(), .stopSession)
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .none)
        XCTAssertFalse(lifecycle.shouldRun)

        // Becoming active while the camera view is off-screen must not start the session.
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: false), .stopSession)
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: true), .none)

        // Reappearing restarts the already-configured session.
        XCTAssertEqual(lifecycle.viewAppeared(isAppActive: true), .startSession)
    }

    func testStartsWhenBackgroundedAndReactivatedBeforeConfigurationFinishes() {
        var lifecycle = SessionLifecycle()
        XCTAssertEqual(lifecycle.viewAppeared(isAppActive: true), .none)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: false), .stopSession)
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: true), .none)
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)
    }

    func testCameraSwitchWhileBackgroundedStaysStopped() {
        var lifecycle = SessionLifecycle()
        _ = lifecycle.viewAppeared(isAppActive: true)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)

        // Start switching to the front camera, then move to background before it finishes.
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: false), .stopSession)
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .none)
        XCTAssertFalse(lifecycle.shouldRun)
    }

    func testFailedInitialConfigurationDoesNotStart() {
        var lifecycle = SessionLifecycle()
        _ = lifecycle.viewAppeared(isAppActive: true)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: false), .none)
        XCTAssertFalse(lifecycle.isConfigured)
        XCTAssertFalse(lifecycle.shouldRun)
    }

    func testFailedCameraSwitchKeepsConfiguredSessionRunningOnlyWhenActive() {
        var lifecycle = SessionLifecycle()
        _ = lifecycle.viewAppeared(isAppActive: true)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)

        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: false), .startSession)

        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: false), .stopSession)
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: false), .none)
    }

    func testRejectsConcurrentConfiguration() {
        var lifecycle = SessionLifecycle()
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertFalse(lifecycle.beginConfiguring())
    }

    /// Regression: returning from `.inactive` (e.g. Control Center) sends `.active` while
    /// `isAppActive` is already true, and must not trigger a restart or reapply settings.
    /// A normal `.background` -> `.active` transition still stops and restarts the session.
    func testRedundantActiveDoesNotRestartWhileBackgroundToActiveDoes() {
        var lifecycle = SessionLifecycle()
        XCTAssertEqual(lifecycle.viewAppeared(isAppActive: true), .none)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)

        // Already active: returning from `.inactive` must be a no-op.
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: true), .none)
        XCTAssertTrue(lifecycle.shouldRun)

        // Normal background -> active still stops and restarts.
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: false), .stopSession)
        XCTAssertFalse(lifecycle.shouldRun)
        XCTAssertEqual(lifecycle.scenePhaseChanged(isActive: true), .startSession)
        XCTAssertTrue(lifecycle.shouldRun)
    }

    /// Regression: accepting a camera switch synchronously claims `isConfiguring`, so a shutter
    /// press right after the switch is accepted is rejected until the switch finishes.
    func testCaptureRejectedImmediatelyAfterSwitchAccepted() {
        var lifecycle = SessionLifecycle()
        _ = lifecycle.viewAppeared(isAppActive: true)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)

        // Switch accepted synchronously before its async work runs.
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertFalse(lifecycle.beginCapture())
        XCTAssertEqual(lifecycle.inflightCaptures, 0)

        // Capture is accepted again once the switch finishes.
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)
        XCTAssertTrue(lifecycle.beginCapture())
        XCTAssertEqual(lifecycle.inflightCaptures, 1)
    }

    /// Regression: once a capture starts, a camera switch is rejected until all in-flight
    /// captures finish.
    func testSwitchRejectedImmediatelyAfterCaptureStarts() {
        var lifecycle = SessionLifecycle()
        _ = lifecycle.viewAppeared(isAppActive: true)
        XCTAssertTrue(lifecycle.beginConfiguring())
        XCTAssertEqual(lifecycle.finishConfiguring(succeeded: true), .startSession)

        XCTAssertTrue(lifecycle.beginCapture())
        XCTAssertTrue(lifecycle.beginCapture())
        XCTAssertFalse(lifecycle.canBeginConfiguring)
        XCTAssertFalse(lifecycle.beginConfiguring())

        lifecycle.endCapture()
        XCTAssertFalse(lifecycle.beginConfiguring())

        lifecycle.endCapture()
        XCTAssertTrue(lifecycle.canBeginConfiguring)
        XCTAssertTrue(lifecycle.beginConfiguring())
    }

    /// INV-SESSION-1: after any random sequence of lifecycle, configuration, and capture events,
    /// configuration and in-flight captures never overlap, and whenever configuration is idle the
    /// simulated session's running state equals `shouldRun`.
    func testInvariantRunningStateMatchesShouldRunAcrossRandomSequences() {
        var rng = SplitMix64(seed: 151)
        var lifecycle = SessionLifecycle()
        var isRunning = false
        var history: [String] = []

        func apply(_ action: SessionLifecycle.Action) {
            switch action {
            case .none: break
            case .startSession: isRunning = true
            case .stopSession: isRunning = false
            }
        }

        for step in 0..<2_000 {
            let op = Int.random(in: 0..<8, using: &rng)
            switch op {
            case 0:
                let active = Bool.random(using: &rng)
                history.append("appear(\(active))")
                apply(lifecycle.viewAppeared(isAppActive: active))
            case 1:
                history.append("disappear")
                apply(lifecycle.viewDisappeared())
            case 2:
                let active = Bool.random(using: &rng)
                history.append("scene(\(active))")
                apply(lifecycle.scenePhaseChanged(isActive: active))
            case 3:
                history.append("beginConfig")
                _ = lifecycle.beginConfiguring()
            case 4:
                if lifecycle.isConfiguring {
                    let ok = Bool.random(using: &rng)
                    history.append("finishConfig(\(ok))")
                    apply(lifecycle.finishConfiguring(succeeded: ok))
                }
            case 5:
                history.append("beginCapture")
                _ = lifecycle.beginCapture()
            case 6:
                if lifecycle.inflightCaptures > 0 {
                    history.append("endCapture")
                    lifecycle.endCapture()
                }
            default:
                if lifecycle.isConfiguring {
                    history.append("finishConfig(true)")
                    apply(lifecycle.finishConfiguring(succeeded: true))
                }
            }
            if history.count > 12 { history.removeFirst() }

            XCTAssertFalse(
                lifecycle.isConfiguring && lifecycle.inflightCaptures > 0,
                "step=\(step) recent=\(history) state=\(lifecycle)")
            if !lifecycle.isConfiguring {
                XCTAssertEqual(
                    isRunning, lifecycle.shouldRun,
                    "step=\(step) recent=\(history) state=\(lifecycle)")
            }
        }
    }
}
