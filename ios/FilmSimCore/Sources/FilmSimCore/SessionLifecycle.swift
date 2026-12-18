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

    public init() {}

    /// True when the session has been configured and both the camera screen and the app are active.
    public var shouldRun: Bool {
        isConfigured && isViewVisible && isAppActive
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
    public mutating func scenePhaseChanged(isActive: Bool) -> Action {
        isAppActive = isActive
        if !isActive {
            return (isConfigured || isConfiguring) ? .stopSession : .none
        }
        guard shouldRun, !isConfiguring else { return .none }
        return .startSession
    }

    /// Marks the start of an asynchronous configuration or camera switch on `sessionQueue`.
    /// Returns false when another configuration is already in flight.
    public mutating func beginConfiguring() -> Bool {
        guard !isConfiguring else { return false }
        isConfiguring = true
        return true
    }

    /// Marks completion of an asynchronous configuration or camera switch.
    /// Starts the session only if the view is still visible and the app is still active.
    public mutating func finishConfiguring(succeeded: Bool) -> Action {
        isConfiguring = false
        if succeeded { isConfigured = true }
        return shouldRun ? .startSession : .none
    }
}
