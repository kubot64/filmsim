import Foundation

/// Collects the RAW photo and the optional iPhone-processed photo delivered by
/// `AVCapturePhotoCaptureDelegate` for one capture, keeping their errors separate.
///
/// The processed photo is always requested alongside RAW so Debug builds can save it for
/// comparison (#71), so a failure on the processed photo alone must not discard a valid RAW.
public struct CaptureDelivery: Sendable {
    public enum Outcome: Sendable {
        /// The capture succeeded and delivered RAW data. `processedData` is nil when the
        /// processed photo was omitted or failed; `processedError` records that failure if any.
        case ready(rawData: Data, processedData: Data?, processedError: (any Error)?)
        /// The capture failed overall or failed to deliver RAW data.
        case captureFailed(any Error)
        /// No error was reported, yet no RAW data arrived.
        case missingRaw
    }

    private var rawData: Data?
    private var rawError: (any Error)?
    private var processedData: Data?
    private var processedError: (any Error)?

    public init() {}

    /// Records one `photoOutput(_:didFinishProcessingPhoto:error:)` callback.
    public mutating func receivePhoto(isRaw: Bool, data: Data?, error: (any Error)?) {
        if isRaw {
            if let error {
                if rawError == nil { rawError = error }
            } else if let data {
                rawData = data
            }
        } else {
            if let error {
                if processedError == nil { processedError = error }
            } else if let data {
                processedData = data
            }
        }
    }

    /// Resolves the capture on `photoOutput(_:didFinishCaptureFor:error:)`.
    public func finish(captureError: (any Error)?) -> Outcome {
        if let captureError { return .captureFailed(captureError) }
        if let rawError { return .captureFailed(rawError) }
        guard let rawData else { return .missingRaw }
        return .ready(rawData: rawData, processedData: processedData, processedError: processedError)
    }
}
