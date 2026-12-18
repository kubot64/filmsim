import AVFoundation
import FilmSimCore
import SwiftUI

/// AVFoundation session configured for Bayer RAW. Requests the largest photo size, but 48MP
/// main cameras return 12MP Bayer RAW (docs/adr/0002). Opens on the back main camera; the front
/// camera can be switched to (#45), and shoots Bayer RAW the same way at a fixed 24mm.
@MainActor
final class CameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "CameraController.session")
    private let output = AVCapturePhotoOutput()
    /// Frames for the live preview with the film simulation (#50).
    private let videoOutput = AVCaptureVideoDataOutput()
    let previewRenderer = PreviewRenderer()
    private var device: AVCaptureDevice?
    /// How the phone is held, for the shot's orientation (#44). The camera in use's. The interface
    /// stays portrait.
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    /// The back camera's, which `HoldingOrientation` reads whichever camera is in use.
    private var holdingCoordinator: AVCaptureDevice.RotationCoordinator?
    private var holdingObservation: NSKeyValueObservation?
    private var lensObservation: NSKeyValueObservation?
    private var focusSettling = FocusSettling()
    private var sessionLifecycle = SessionLifecycle()
    /// Waits `FocusSettling.settleDelay` after the latest bigger lens step; a newer one cancels it.
    private var settleWait: Task<Void, Never>?
    /// Degrees the controls turn so they read upright however the phone is held (#43).
    /// Follows gravity, so it works with the system rotation lock on too.
    @Published private(set) var controlRotation = 0.0
    private var inflight: [Int64: PendingCapture] = [:]

    @Published var isReady = false
    /// The camera in use (#45). The app always opens on the back camera.
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    /// True when the phone has a front camera to switch to.
    @Published private(set) var hasFrontCamera = false
    /// Details for development (Settings → 開発用). Shown on the camera screen only when enabled.
    @Published var status = "起動中…"
    /// A short message the person taking pictures needs, such as a failed save. Shown briefly.
    @Published private(set) var notice: Notice?
    /// Incremented when the exposure starts, so the preview darkens with the shutter sound.
    @Published private(set) var shutterFlash = 0
    /// Incremented each time the lens comes to rest after refocusing (`FocusSettling`), so the focus
    /// frame shows green for a moment. Nothing tells a failed focus apart; the lens just stops.
    @Published private(set) var focusSettled = 0
    /// Shots taken and not yet saved or failed. The thumbnail spins while this is above zero.
    private var developingCount = 0
    @Published private(set) var isDeveloping = false

    struct Notice: Equatable {
        let id = UUID()
        let text: String
    }
    /// 35mm-equivalent crop for the next shot. Stored under `FocalLength.storageKey`,
    /// which the settings and develop screens also write. Always 24mm with the front camera, which
    /// leaves the stored choice for the back camera.
    @Published private(set) var focalLength = FocalLength.stored()
    /// Format width/height of the active camera. 4:3 until the format is known.
    @Published private(set) var sensorAspect = PreviewGeometry.defaultSensorAspect
    /// The part of the sensor the preview shows, which is what the shot keeps.
    var previewCrop: CGRect { PreviewGeometry.crop(sensorAspect: sensorAspect, focalLength: focalLength) }
    /// Capture-time exposure compensation in EV (`ExposureCompensation`), separate from the recipe's
    /// brightness. Not set on the camera, which exposes at ±0: the preview and the develop step
    /// apply it as a gain (#65). Stored under `ExposureCompensation.storageKey`.
    @Published private(set) var exposureBias = ExposureCompensation.stored()
    /// Set by a long press on the preview; cleared by the next tap.
    @Published var isAEAFLocked = false
    /// Where focus and exposure are measured, as a point on the preview (0...1, top-left origin).
    /// Kept in screen terms like a camera's AF point (#46): changing the focal length keeps the
    /// frame where it is on screen and focuses on whatever is there now.
    @Published private(set) var focusViewPoint = CGPoint(x: 0.5, y: 0.5)

    struct PendingCapture {
        /// The recipe and focal length when the shutter was pressed; a later change applies to the next shot.
        let recipe: SavedRecipe
        let focalLength: FocalLength
        /// Collects RAW and optional iPhone-processed photo callbacks, keeping their errors separate.
        var delivery = CaptureDelivery()
        /// The preview frame at the shutter press, encoded off the main actor (#65). Nil when not saved.
        var previewFrame: Task<Data?, Never>?
        /// The compensation when the shutter was pressed, applied when developing.
        let exposureCompensation: Float
        /// The preview frame's median brightness at the shutter press, measured off the main actor.
        /// The photo is brought to it (`BrightnessMatch`, #92). Nil without a frame.
        var previewMedian: Task<Double?, Never>?
    }

    private struct SessionSetupBox: @unchecked Sendable {
        let session: AVCaptureSession
        let device: AVCaptureDevice
        let output: AVCapturePhotoOutput
        let videoOutput: AVCaptureVideoDataOutput
        let previewRenderer: PreviewRenderer?
        let addPreviewOutput: Bool
    }

    func start(isAppActive: Bool = true) async {
        applyStoredExposureBias()
        #if targetEnvironment(simulator)
            await runSimulatedFeed()
        #else
            await startCamera(isAppActive: isAppActive)
        #endif
    }

    func stop() {
        apply(sessionLifecycle.viewDisappeared())
    }

    func setSceneActive(_ isActive: Bool) {
        let action = sessionLifecycle.scenePhaseChanged(isActive: isActive)
        if action == .startSession { applyStoredSettings() }
        apply(action)
    }

    private func apply(_ action: SessionLifecycle.Action) {
        switch action {
        case .none:
            break
        case .startSession:
            sessionQueue.async { [session] in
                if !session.isRunning { session.startRunning() }
            }
        case .stopSession:
            settleWait?.cancel()
            settleWait = nil
            sessionQueue.async { [session] in
                if session.isRunning { session.stopRunning() }
            }
        }
    }

    private func startCamera(isAppActive: Bool) async {
        let initialAction = sessionLifecycle.viewAppeared(isAppActive: isAppActive)
        // `.task` runs again each time the Camera tab reappears; configure the session only once.
        if device != nil {
            if initialAction == .startSession { applyStoredSettings() }
            apply(initialAction)
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            fail("カメラの許可がありません"); return
        }
        if device != nil {
            if sessionLifecycle.shouldRun {
                applyStoredSettings()
                apply(.startSession)
            }
            return
        }
        guard let back = Self.wideCamera(.back) else {
            fail("広角カメラがありません"); return
        }
        if holdingCoordinator == nil {
            hasFrontCamera = Self.wideCamera(.front) != nil
            let holding = AVCaptureDevice.RotationCoordinator(device: back, previewLayer: nil)
            holdingCoordinator = holding
            holdingObservation = holding.observe(
                \.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]
            ) { [weak self] c, _ in
                let rotation = HoldingOrientation.controlRotation(
                    captureAngle: Double(c.videoRotationAngleForHorizonLevelCapture))
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.controlRotation = rotation }
                }
            }
        }
        guard sessionLifecycle.beginConfiguring() else { return }
        _ = await applyCameraConfiguration(back, addPreviewOutput: true)
    }

    private static func wideCamera(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    /// Makes `device` the session's camera on `sessionQueue` and sets everything that follows the
    /// camera: the sensor's aspect, the shot's orientation, the lens watch, the focal length, focus
    /// and exposure. On failure the session keeps the camera it had (`PhotoSessionBuilder`).
    /// Callers must have already claimed the configuration slot via `sessionLifecycle.beginConfiguring()`.
    private func applyCameraConfiguration(_ device: AVCaptureDevice, addPreviewOutput: Bool) async -> Bool {
        let box = SessionSetupBox(
            session: session, device: device, output: output, videoOutput: videoOutput,
            previewRenderer: previewRenderer, addPreviewOutput: addPreviewOutput)
        let outcome = await withCheckedContinuation { continuation in
            sessionQueue.async {
                let result = PhotoSessionBuilder.configurePhotoSession(
                    box.session, device: box.device, output: box.output)
                if case .success = result {
                    if box.addPreviewOutput {
                        Self.addPreviewOutput(
                            to: box.session, videoOutput: box.videoOutput, previewRenderer: box.previewRenderer)
                    }
                    Self.keepUnmirrored(output: box.output, videoOutput: box.videoOutput)
                }
                continuation.resume(returning: result)
            }
        }
        switch outcome {
        case .failure(let message):
            fail(message)
            apply(sessionLifecycle.finishConfiguring(succeeded: false))
            return false
        case .success(let info):
            self.device = device
            cameraPosition = device.position
            previewRenderer?.setMirrored(device.position == .front)
            sensorAspect = info.sensorAspect ?? PreviewGeometry.defaultSensorAspect
            rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            settleWait?.cancel()
            settleWait = nil
            focusSettling = FocusSettling()
            lensObservation = device.observe(\.lensPosition, options: [.initial, .new]) { [weak self] d, _ in
                let position = d.lensPosition
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.lensMoved(to: position) }
                }
            }
            focusViewPoint = CGPoint(x: 0.5, y: 0.5)
            isAEAFLocked = false
            setFocalLength(FocalLength.stored())
            exposeAtZeroBias(device)
            reportBayerStatus(maxPhotoSize: info.maxPhotoSize, dimensionList: info.dimensionList)
            apply(sessionLifecycle.finishConfiguring(succeeded: true))
            return true
        }
    }

    /// Switches between the back and the front camera (#45) on `sessionQueue`. Focus and exposure
    /// go back to the centre, unlocked. Ignored while a shot is still being taken or a session
    /// configuration is already running.
    func switchCamera() {
        guard device != nil, sessionLifecycle.canBeginConfiguring else { return }
        let target: AVCaptureDevice.Position = cameraPosition == .back ? .front : .back
        guard let next = Self.wideCamera(target) else {
            fail(target == .front ? "前面カメラがありません" : "広角カメラがありません"); return
        }
        guard sessionLifecycle.beginConfiguring() else { return }
        Task { [weak self] in
            _ = await self?.applyCameraConfiguration(next, addPreviewOutput: false)
        }
    }

    /// The front camera's photo and frames are not mirrored, so the saved photo reads like the scene
    /// (#45; checked on an iPhone 18 Pro Max). The preview flips them itself (`PreviewRenderer`).
    /// Connections are made anew when the camera changes.
    nonisolated private static func keepUnmirrored(
        output: AVCapturePhotoOutput,
        videoOutput: AVCaptureVideoDataOutput
    ) {
        for connection in [output.connection(with: .video), videoOutput.connection(with: .video)].compactMap({ $0 })
        where connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    #if targetEnvironment(simulator)
        /// Feeds `SimulatorScene` to the live preview, since the Simulator has no camera. The shutter
        /// stays off (`isReady` is false): there is no RAW to develop. Runs until the caller's task is
        /// cancelled, so the view's `.task` stops it when the camera screen goes away.
        private func runSimulatedFeed() async {
            guard let previewRenderer else { return }
            status = "シミュレータ：合成した映像"
            let scene = SimulatorScene.image(sensorAspect: sensorAspect)
            // Redrawn at a camera-like rate so size and focal-length changes show without a frame.
            while !Task.isCancelled {
                previewRenderer.receive(scene)
                do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
            }
        }
    #endif

    /// A bigger step restarts the wait; creeping in only starts one if none is running.
    private func lensMoved(to position: Float) {
        let moving = focusSettling.lensMoved(to: position)
        guard moving || settleWait == nil else { return }
        settleWait?.cancel()
        settleWait = Task { [weak self] in
            // A cancelled sleep throws: a newer move is waiting instead.
            do { try await Task.sleep(for: FocusSettling.settleDelay) } catch { return }
            guard let self else { return }
            self.settleWait = nil
            if self.focusSettling.lensStopped() { self.focusSettled += 1 }
        }
    }

    /// Frames stay in the sensor-native orientation; `PreviewRenderer` crops and turns them.
    nonisolated private static func addPreviewOutput(
        to session: AVCaptureSession,
        videoOutput: AVCaptureVideoDataOutput,
        previewRenderer: PreviewRenderer?
    ) {
        guard let previewRenderer else { return }
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(previewRenderer, queue: previewRenderer.sampleQueue)
        session.beginConfiguration()
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        session.commitConfiguration()
    }

    /// Film simulation for the live preview. Loads the LUT the same way the develop step does.
    func updatePreviewLook(_ recipe: Recipe) async {
        let pipeline = await Developer.shared.pipeline(for: recipe)
        // A later recipe may have started while this LUT loaded; `.task(id:)` cancelled this one.
        guard !Task.isCancelled else { return }
        previewRenderer?.setLook(pipeline, recipe: recipe)
    }

    /// The settings screen may have changed the stored focal length and exposure compensation.
    func applyStoredSettings() {
        applyStoredExposureBias()
        setFocalLength(FocalLength.stored())
    }

    private func reportBayerStatus(maxPhotoSize: String, dimensionList: String) {
        let bayer = output.bayerRAWFormats
        if maxPhotoSize.isEmpty {
            status = "写真フォーマットがありません"
            isReady = false
            return
        }
        // The requested size is not the RAW size: 48MP main cameras return 12MP Bayer RAW (#5).
        let camera = cameraPosition == .front ? "前面" : "背面"
        status = "\(camera) Bayer RAW \(bayer.count)（写真の最大 \(maxPhotoSize)、候補 \(dimensionList)）"
        isReady = !bayer.isEmpty
        if !isReady {
            status += output.availableRawPhotoPixelFormatTypes.isEmpty ? " — RAW なし" : " — Bayer RAW なし"
        }
    }

    /// Only the crop changes: the whole sensor is still captured, and the preview crops to match.
    /// The focus frame stays put on screen, so the device point under it is set again.
    /// With the front camera the choice is stored for the back camera and the crop stays at 24mm.
    func setFocalLength(_ newValue: FocalLength) {
        UserDefaults.standard.set(newValue.rawValue, forKey: FocalLength.storageKey)
        focalLength = cameraPosition == .front ? .mm24 : newValue
        previewRenderer?.setFocalLength(focalLength)
        focusAndExpose(atView: focusViewPoint, lock: isAEAFLocked)
    }

    /// Sets the compensation to `ev` (snapped to thirds), stores it and hands it to the preview.
    /// The camera's own exposure stays at ±0 (`exposeAtZeroBias`).
    func setExposureBias(to ev: Float) {
        let target = ExposureCompensation.stepped(ev, by: 0)
        exposureBias = target
        ExposureCompensation.store(target)
        previewRenderer?.setExposureCompensation(Double(target))
    }

    private func applyStoredExposureBias() {
        setExposureBias(to: ExposureCompensation.stored())
    }

    /// The camera's auto exposure targets ±0 whatever the dial says (#65). Builds before #65 set
    /// the dial's value here.
    private func exposeAtZeroBias(_ device: AVCaptureDevice) {
        do {
            try device.withLockedConfiguration { $0.setExposureTargetBias(0, completionHandler: nil) }
        } catch {
            status = "露出を合わせられません: \(error.localizedDescription)"
        }
    }

    /// `viewPoint` is normalized to the preview (`PreviewGeometry`).
    /// A tap keeps focusing and metering at the point until the next tap, like a fixed AF point (#46);
    /// it does not go back to the centre when the scene changes. A long press (`lock`) measures once
    /// and holds until the next tap. The exposure compensation still applies while exposure is held.
    func focusAndExpose(atView viewPoint: CGPoint, lock: Bool) {
        focusViewPoint = viewPoint
        applyFocusAndExposure(
            at: devicePoint(fromView: viewPoint),
            focus: lock ? .autoFocus : .continuousAutoFocus,
            exposure: lock ? .autoExpose : .continuousAutoExposure,
            locked: lock,
            failureStatus: "ピントと露出を合わせられません"
        )
    }

    /// The preview shows the video output's frames turned like the back camera's sensor, and the
    /// front camera's flipped like a mirror, so a view point maps to a point on the frame
    /// (`PreviewGeometry`). The back camera's frames are the
    /// device's coordinates as they are. The front camera's arrive turned (`videoRotationAngle` 270
    /// on an iPhone 18 Pro Max), so AVFoundation converts the frame point to the device's (#45).
    private func devicePoint(fromView viewPoint: CGPoint) -> CGPoint {
        let onFrame = PreviewGeometry.devicePoint(
            fromView: viewPoint, crop: previewCrop, mirrored: cameraPosition == .front)
        guard let size = previewRenderer?.latestFrame()?.image.extent.size, size.width > 0, size.height > 0,
            videoOutput.connection(with: .video) != nil
        else { return onFrame }
        // The output's coordinates are the frame's pixels.
        let pixel = CGRect(x: onFrame.x * size.width, y: onFrame.y * size.height, width: 0, height: 0)
        return videoOutput.metadataOutputRectConverted(fromOutputRect: pixel).origin
    }

    private func applyFocusAndExposure(
        at point: CGPoint,
        focus: AVCaptureDevice.FocusMode,
        exposure: AVCaptureDevice.ExposureMode,
        locked: Bool,
        failureStatus: String
    ) {
        guard let device else { return }
        do {
            try device.withLockedConfiguration {
                if $0.isFocusPointOfInterestSupported, $0.isFocusModeSupported(focus) {
                    $0.focusPointOfInterest = point
                    $0.focusMode = focus
                }
                if $0.isExposurePointOfInterestSupported, $0.isExposureModeSupported(exposure) {
                    $0.exposurePointOfInterest = point
                    $0.exposureMode = exposure
                }
            }
            isAEAFLocked = locked
        } catch {
            status = "\(failureStatus): \(error.localizedDescription)"
        }
    }

    private func fail(_ message: String) {
        status = message
        notice = Notice(text: message)
    }

    func capture(recipe: SavedRecipe) {
        guard !sessionLifecycle.isConfiguring else { return }
        guard let rawType = output.bayerRAWFormats.first else {
            fail("Bayer RAW のピクセルフォーマットがありません"); return
        }
        guard sessionLifecycle.beginCapture() else { return }
        let settings = AVCapturePhotoSettings(
            rawPixelFormatType: rawType, processedFormat: [AVVideoCodecKey: AVVideoCodecType.hevc])
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        // Record how the phone is held; the DNG keeps the sensor-native pixels and an orientation tag,
        // and the develop step crops before turning (#44).
        if let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture,
            let connection = output.connection(with: .video),
            connection.isVideoRotationAngleSupported(angle)
        {
            connection.videoRotationAngle = angle
        }
        // photoQualityPrioritization must stay at its default: setting it on RAW settings throws.
        var pending = PendingCapture(recipe: recipe, focalLength: focalLength, exposureCompensation: exposureBias)
        if let frame = previewRenderer?.latestFrame() {
            let focal = focalLength
            pending.previewMedian = Task.detached(priority: .userInitiated) {
                frame.medianLuminance(focalLength: focal)
            }
            if AppPreferences.savePreviewFrame {
                pending.previewFrame = Task.detached(priority: .utility) { frame.png() }
            }
        }
        inflight[settings.uniqueID] = pending
        beginDeveloping()
        output.capturePhoto(with: settings, delegate: self)
    }

    private func beginDeveloping() {
        developingCount += 1
        if !isDeveloping { isDeveloping = true }
    }

    private func endDeveloping() {
        developingCount = max(0, developingCount - 1)
        let developing = developingCount > 0
        if isDeveloping != developing { isDeveloping = developing }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_: AVCapturePhotoOutput, willCapturePhotoFor _: AVCaptureResolvedPhotoSettings) {
        // Exposure is starting, and the photo output plays the shutter sound now. Don't add one.
        // This callback is not on the main actor. It fires once per capture request.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.shutterFlash += 1 }
        }
    }

    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?
    ) {
        let id = photo.resolvedSettings.uniqueID
        let isRaw = photo.isRawPhoto
        let data = photo.fileDataRepresentation()
        let photoError = error
        // FIFO main-queue dispatch preserves delegate delivery order before didFinishCaptureFor.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.inflight[id]?.delivery.receivePhoto(isRaw: isRaw, data: data, error: photoError)
            }
        }
    }

    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let id = resolvedSettings.uniqueID
        let rawDims = resolvedSettings.rawPhotoDimensions
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let pending = self.inflight.removeValue(forKey: id) else { return }
                self.sessionLifecycle.endCapture()
                let raw: Data
                let processed: Data?
                let processedError: (any Error)?
                switch pending.delivery.finish(captureError: error) {
                case .captureFailed(let err):
                    self.fail("撮影に失敗しました: \(err.localizedDescription)")
                    self.endDeveloping()
                    return
                case .missingRaw:
                    self.fail("RAW データが返りませんでした")
                    self.endDeveloping()
                    return
                case .ready(let rawData, let processedData, let err):
                    raw = rawData
                    processed = processedData
                    processedError = err
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Paired with `beginDeveloping` in `capture`. Runs after the save, including on failure,
                    // so the thumbnail stops spinning when the short notice appears.
                    defer { self.endDeveloping() }
                    let saved = await Developer.shared.developAndSave(
                        rawData: raw,
                        saveDNG: AppPreferences.saveDNG,
                        previewFramePNG: await pending.previewFrame?.value,
                        iPhonePhotoHEIC: AppPreferences.saveIPhonePhoto ? processed : nil,
                        archive: AppPreferences.keepCaptures ? AppPreferences.captureArchive : nil,
                        recipe: pending.recipe.recipe,
                        exposureCompensation: Double(pending.exposureCompensation),
                        previewMedian: await pending.previewMedian?.value,
                        focalLength: pending.focalLength
                    )
                    if saved.savedAnything {
                        ShotStore.shared.append(
                            ShotRecord(
                                date: Date(), heicAssetID: saved.heicAssetID, dngAssetID: saved.dngAssetID,
                                recipeName: pending.recipe.name, recipe: pending.recipe.recipe,
                                focalLength: pending.focalLength,
                                exposureCompensation: Double(pending.exposureCompensation),
                                brightnessMatch: saved.brightnessMatch
                            ), thumbnailJPEG: saved.thumbnailJPEG)
                    }
                    self.status = "RAW \(rawDims.width)x\(rawDims.height)、\(raw.count / 1_000_000)MB。\(saved.message)"
                    if let failure = saved.archiveFailure { self.status += "（端末に残せませんでした: \(failure)）" }
                    if AppPreferences.saveIPhonePhoto, let processedError {
                        self.status += "（iPhone 写真なし: \(processedError.localizedDescription)）"
                    }
                    if !saved.result.isSuccess { self.notice = Notice(text: saved.message) }
                }
            }
        }
    }
}
