import FilmSimCore
import Foundation

/// App-level UserDefaults keys that are not part of FilmSimCore.
enum AppPreferences {
    /// Whether develop-and-save also writes the original DNG to the photo library.
    static let saveDNGKey = "saveDNG"
    /// Whether the camera screen shows the development status line (RAW size, save result).
    static let showStatusKey = "showCameraStatus"
    /// Whether each shot also saves the preview frame as a PNG, to measure the preview (#65).
    static let savePreviewFrameKey = "savePreviewFrame"
    /// Whether each shot also saves the photo the iPhone processed itself (HEIC), as a reference
    /// for the white balance (#71).
    static let saveIPhonePhotoKey = "saveIPhonePhoto"
    /// Whether each shot's saved files are also kept in the app's container for the Mac to copy
    /// (`CaptureArchive`, scripts/pull_captures.sh).
    static let keepCapturesKey = "keepCapturesForMac"

    /// Application Support/Captures: where `keepCaptures` puts the files.
    static let captureArchive = CaptureArchive(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Captures", isDirectory: true))

    /// Settings' development section (#59) exists only in Debug builds. The App Store build
    /// (Release) hides it, so its switches stay off there whatever an earlier Debug install stored.
    #if DEBUG
        static let hasDevelopmentSettings = true
    #else
        static let hasDevelopmentSettings = false
    #endif

    /// Read at capture time. On in Debug builds until switched off.
    static var saveDNG: Bool {
        hasDevelopmentSettings && UserDefaults.standard.bool(forKey: saveDNGKey)
    }

    /// Read at capture time. Off until switched on.
    static var savePreviewFrame: Bool {
        hasDevelopmentSettings && UserDefaults.standard.bool(forKey: savePreviewFrameKey)
    }

    /// Read at capture time. Off until switched on.
    static var saveIPhonePhoto: Bool {
        hasDevelopmentSettings && UserDefaults.standard.bool(forKey: saveIPhonePhotoKey)
    }

    /// Read at capture time. Off until switched on.
    static var keepCaptures: Bool {
        hasDevelopmentSettings && UserDefaults.standard.bool(forKey: keepCapturesKey)
    }
}
