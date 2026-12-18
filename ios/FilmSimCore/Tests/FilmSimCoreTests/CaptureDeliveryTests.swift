import XCTest

@testable import FilmSimCore

final class CaptureDeliveryTests: XCTestCase {
    private enum TestError: Error, Equatable {
        case capture
        case raw
        case processed
    }

    private let sampleRaw = Data([0x49, 0x49, 0x2A, 0x00])
    private let sampleProcessed = Data([0x00, 0x00, 0x00, 0x18])

    func testBothRawAndProcessedSucceedInEitherOrder() {
        for rawFirst in [true, false] {
            var delivery = CaptureDelivery()
            if rawFirst {
                delivery.receivePhoto(isRaw: true, data: sampleRaw, error: nil)
                delivery.receivePhoto(isRaw: false, data: sampleProcessed, error: nil)
            } else {
                delivery.receivePhoto(isRaw: false, data: sampleProcessed, error: nil)
                delivery.receivePhoto(isRaw: true, data: sampleRaw, error: nil)
            }
            guard case .ready(let raw, let processed, let processedError) = delivery.finish(captureError: nil) else {
                XCTFail("Expected .ready (rawFirst=\(rawFirst))")
                return
            }
            XCTAssertEqual(raw, sampleRaw)
            XCTAssertEqual(processed, sampleProcessed)
            XCTAssertNil(processedError)
        }
    }

    /// Processed photo failure alone must not discard a valid RAW; the caller still develops and
    /// saves the shot, just without the optional iPhone-processed HEIC.
    func testProcessedPhotoFailureStillDeliversRaw() {
        for rawFirst in [true, false] {
            var delivery = CaptureDelivery()
            if rawFirst {
                delivery.receivePhoto(isRaw: true, data: sampleRaw, error: nil)
                delivery.receivePhoto(isRaw: false, data: nil, error: TestError.processed)
            } else {
                delivery.receivePhoto(isRaw: false, data: nil, error: TestError.processed)
                delivery.receivePhoto(isRaw: true, data: sampleRaw, error: nil)
            }
            guard case .ready(let raw, let processed, let processedError) = delivery.finish(captureError: nil) else {
                XCTFail("Expected .ready (rawFirst=\(rawFirst))")
                return
            }
            XCTAssertEqual(raw, sampleRaw)
            XCTAssertNil(processed)
            XCTAssertEqual(processedError as? TestError, .processed)
        }
    }

    func testProcessedPhotoErrorIgnoresDataPassedAlongsideError() {
        var delivery = CaptureDelivery()
        delivery.receivePhoto(isRaw: true, data: sampleRaw, error: nil)
        delivery.receivePhoto(isRaw: false, data: sampleProcessed, error: TestError.processed)
        guard case .ready(let raw, let processed, let processedError) = delivery.finish(captureError: nil) else {
            XCTFail("Expected .ready")
            return
        }
        XCTAssertEqual(raw, sampleRaw)
        XCTAssertNil(processed)
        XCTAssertEqual(processedError as? TestError, .processed)
    }

    func testRawPhotoFailureFailsCaptureEvenWhenProcessedSucceeds() {
        var delivery = CaptureDelivery()
        delivery.receivePhoto(isRaw: false, data: sampleProcessed, error: nil)
        delivery.receivePhoto(isRaw: true, data: nil, error: TestError.raw)
        guard case .captureFailed(let error) = delivery.finish(captureError: nil) else {
            XCTFail("Expected .captureFailed")
            return
        }
        XCTAssertEqual(error as? TestError, .raw)
    }

    func testBothPhotosFailReportsRawError() {
        var delivery = CaptureDelivery()
        delivery.receivePhoto(isRaw: false, data: nil, error: TestError.processed)
        delivery.receivePhoto(isRaw: true, data: nil, error: TestError.raw)
        guard case .captureFailed(let error) = delivery.finish(captureError: nil) else {
            XCTFail("Expected .captureFailed")
            return
        }
        XCTAssertEqual(error as? TestError, .raw)
    }

    func testCaptureErrorTakesPrecedenceOverValidRawAndRawError() {
        var withRaw = CaptureDelivery()
        withRaw.receivePhoto(isRaw: true, data: sampleRaw, error: nil)
        guard case .captureFailed(let error1) = withRaw.finish(captureError: TestError.capture) else {
            XCTFail("Expected .captureFailed")
            return
        }
        XCTAssertEqual(error1 as? TestError, .capture)

        var withRawError = CaptureDelivery()
        withRawError.receivePhoto(isRaw: true, data: nil, error: TestError.raw)
        guard case .captureFailed(let error2) = withRawError.finish(captureError: TestError.capture) else {
            XCTFail("Expected .captureFailed")
            return
        }
        XCTAssertEqual(error2 as? TestError, .capture)
    }

    func testMissingRawWithoutError() {
        var processedOnly = CaptureDelivery()
        processedOnly.receivePhoto(isRaw: false, data: sampleProcessed, error: nil)
        guard case .missingRaw = processedOnly.finish(captureError: nil) else {
            XCTFail("Expected .missingRaw when only processed photo arrived")
            return
        }

        var processedFailed = CaptureDelivery()
        processedFailed.receivePhoto(isRaw: false, data: nil, error: TestError.processed)
        guard case .missingRaw = processedFailed.finish(captureError: nil) else {
            XCTFail("Expected .missingRaw when processed failed and no RAW arrived")
            return
        }
    }

    /// INV-CAPTURE-1: across random callback combinations and arrival orders, a capture with no
    /// capture-level error and a valid RAW always yields `.ready` with that RAW, regardless of
    /// whether the processed photo succeeded, failed, or never arrived.
    func testInvariantValidRawNeverDiscardedByProcessedPhotoState() {
        var rng = SplitMix64(seed: 150)
        for step in 0..<500 {
            let rawKind = Int.random(in: 0..<3, using: &rng)  // 0: ok, 1: error, 2: absent
            let processedKind = Int.random(in: 0..<3, using: &rng)  // 0: ok, 1: error, 2: absent
            let hasCaptureError = Bool.random(using: &rng)
            let rawFirst = Bool.random(using: &rng)

            var delivery = CaptureDelivery()
            let deliverRaw = {
                switch rawKind {
                case 0: delivery.receivePhoto(isRaw: true, data: self.sampleRaw, error: nil)
                case 1: delivery.receivePhoto(isRaw: true, data: nil, error: TestError.raw)
                default: break
                }
            }
            let deliverProcessed = {
                switch processedKind {
                case 0: delivery.receivePhoto(isRaw: false, data: self.sampleProcessed, error: nil)
                case 1: delivery.receivePhoto(isRaw: false, data: nil, error: TestError.processed)
                default: break
                }
            }
            if rawFirst {
                deliverRaw()
                deliverProcessed()
            } else {
                deliverProcessed()
                deliverRaw()
            }

            let outcome = delivery.finish(captureError: hasCaptureError ? TestError.capture : nil)
            let context =
                "step=\(step) raw=\(rawKind) processed=\(processedKind) captureErr=\(hasCaptureError) rawFirst=\(rawFirst)"

            if hasCaptureError {
                guard case .captureFailed(let err) = outcome else {
                    XCTFail("Expected .captureFailed: \(context)")
                    return
                }
                XCTAssertEqual(err as? TestError, .capture, context)
            } else if rawKind == 1 {
                guard case .captureFailed(let err) = outcome else {
                    XCTFail("Expected .captureFailed for RAW error: \(context)")
                    return
                }
                XCTAssertEqual(err as? TestError, .raw, context)
            } else if rawKind == 2 {
                guard case .missingRaw = outcome else {
                    XCTFail("Expected .missingRaw: \(context)")
                    return
                }
            } else {
                guard case .ready(let raw, let processed, let processedError) = outcome else {
                    XCTFail("Expected .ready: \(context)")
                    return
                }
                XCTAssertEqual(raw, sampleRaw, context)
                XCTAssertEqual(processed, processedKind == 0 ? sampleProcessed : nil, context)
                XCTAssertEqual(processedError as? TestError, processedKind == 1 ? .processed : nil, context)
            }
        }
    }
}
