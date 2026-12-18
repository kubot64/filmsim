/// Tracks whether the camera session should be running across view visibility, app foreground/background
/// transitions, and asynchronous session configuration (initial setup or camera switching).
///
/// Leaving the screen or moving to the background while configuration is in flight must keep the
/// session stopped once configuration finishes, instead of starting it unconditionally.
public struct SessionLifecycle: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case none
        case startSession
        case stopSession
    }

    public private(set) var isViewVisible = false
    public private(set) var isAppActive = true
    public private(set) var isConfigured = false
    public private(set) var isConfiguring = false
    public private(set) var inflightCaptures = 0

    public init() {}

    /// True when the session has been configured and both the camera screen and the app are active.
    public var shouldRun: Bool {
        isConfigured && isViewVisible && isAppActive
    }

    /// True when no configuration is in flight and no capture is waiting for delegate completion.
    public var canBeginConfiguring: Bool {
        !isConfiguring && inflightCaptures == 0
    }

    /// The camera view appeared (`.task`). Restarts an already-configured session when active,
    /// and stops it if the view reports appearing while the app is in the background.
    public mutating func viewAppeared(isAppActive: Bool) -> Action {
        isViewVisible = true
        self.isAppActive = isAppActive
        if !isAppActive {
            return (isConfigured || isConfiguring) ? .stopSession : .none
        }
        guard shouldRun, !isConfiguring else { return .none }
        return .startSession
    }

    /// The camera view disappeared (`.onDisappear`).
    public mutating func viewDisappeared() -> Action {
        isViewVisible = false
        return (isConfigured || isConfiguring) ? .stopSession : .none
    }

    /// `scenePhase` moved to `.active` (`true`) or `.background` (`false`).
    /// Redundant transitions (for example `.active` -> `.inactive` -> `.active` without entering
    /// `.background`) return `.none` so settings and focus/exposure are not reapplied while active.
    public mutating func scenePhaseChanged(isActive: Bool) -> Action {
        guard isAppActive != isActive else { return .none }
        isAppActive = isActive
        if !isActive {
            return (isConfigured || isConfiguring) ? .stopSession : .none
        }
        guard shouldRun, !isConfiguring else { return .none }
        return .startSession
    }

    /// Marks the start of an asynchronous configuration or camera switch on `sessionQueue`.
    /// Returns false when another configuration or an in-flight capture is running.
    public mutating func beginConfiguring() -> Bool {
        guard canBeginConfiguring else { return false }
        isConfiguring = true
        return true
    }

    /// Marks the start of a photo capture. Returns false while a configuration or camera switch is
    /// in flight, so a shutter press cannot overlap an input change.
    public mutating func beginCapture() -> Bool {
        guard !isConfiguring else { return false }
        inflightCaptures += 1
        return true
    }

    /// Marks the completion of an in-flight photo capture (`didFinishCaptureFor`).
    public mutating func endCapture() {
        inflightCaptures = max(0, inflightCaptures - 1)
    }

    /// Marks completion of an asynchronous configuration or camera switch.
    /// Starts the session only if the view is still visible and the app is still active.
    public mutating func finishConfiguring(succeeded: Bool) -> Action {
        isConfiguring = false
        if succeeded { isConfigured = true }
        return shouldRun ? .startSession : .none
    }
}
