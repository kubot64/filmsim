import CoreImage
import XCTest

@testable import FilmSimCore

final class BrightnessMatchTests: XCTestCase {
    func testStopsBringThePhotoToTheFrame() {
        XCTAssertEqual(BrightnessMatch.stops(frameMedian: 0.1, photoMedian: 0.4), -2, accuracy: 1e-12)
        XCTAssertEqual(BrightnessMatch.stops(frameMedian: 0.2, photoMedian: 0.1), 1, accuracy: 1e-12)
    }

    func testStopsAreLimitedAndZeroForBlack() {
        XCTAssertEqual(BrightnessMatch.stops(frameMedian: 0.1, photoMedian: 0.1 / 512), BrightnessMatch.limitStops)
        XCTAssertEqual(BrightnessMatch.stops(frameMedian: 0.1, photoMedian: 51.2), -BrightnessMatch.limitStops)
        XCTAssertEqual(BrightnessMatch.stops(frameMedian: 0, photoMedian: 0.1), 0)
        XCTAssertEqual(BrightnessMatch.stops(frameMedian: 0.1, photoMedian: 0), 0)
    }

    /// Same split as `block_means` in research/filmsim/preview_frame.py (its test uses this case).
    func testBlockMeansSplitLikeResearch() {
        let width = 7, height = 5
        let values = (0..<(width * height)).map(Double.init)
        let means = BrightnessMatch.blockMeans(values, width: width, height: height, rows: 2, columns: 3)
        XCTAssertEqual(means.count, 6)
        // Rows 0-1 | 2-4, columns 0-1 | 2-3 | 4-6.
        XCTAssertEqual(means[0], [0, 1, 7, 8].reduce(0, +) / 4, accuracy: 1e-12)
        let last = [18, 19, 20, 25, 26, 27, 32, 33, 34].map(Double.init)
        XCTAssertEqual(means[5], last.reduce(0, +) / 9, accuracy: 1e-12)
    }

    func testMedianLikeNumpy() {
        XCTAssertEqual(BrightnessMatch.median([]), 0)
        XCTAssertEqual(BrightnessMatch.median([3, 1, 2]), 2)
        XCTAssertEqual(BrightnessMatch.median([4, 1, 3, 2]), 2.5)
    }

    func testBlockMeansReturnsEmptyForInvalidBounds() {
        XCTAssertEqual(BrightnessMatch.blockMeans([], width: 2, height: 2, rows: 1, columns: 1), [])
        XCTAssertEqual(BrightnessMatch.blockMeans([1, 2, 3, 4], width: 2, height: 2, rows: 0, columns: 1), [])
        XCTAssertEqual(BrightnessMatch.blockMeans([1, 2, 3, 4], width: 2, height: 2, rows: 3, columns: 1), [])
    }

    private let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.linearDisplayP3)!
    ])

    private func flat(_ r: Double, _ g: Double, _ b: Double, width: CGFloat, height: CGFloat) -> CIImage {
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        return CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: space)!)
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func testMedianLuminanceOfAFlatImageIsItsY() throws {
        let y = try XCTUnwrap(
            BrightnessMatch.medianLuminance(of: flat(0.2, 0.1, 0.05, width: 640, height: 480), context: context))
        let weights = RGBSpace.displayP3.luminanceWeights
        XCTAssertEqual(y, 0.2 * weights.x + 0.1 * weights.y + 0.05 * weights.z, accuracy: 1e-4)
    }

    /// The frame and the photo differ in size and orientation; only their brightness counts.
    func testStopsBetweenImagesOfDifferentSizes() throws {
        let frame = flat(0.1, 0.1, 0.1, width: 1920, height: 1440)
        let photo = flat(0.4, 0.4, 0.4, width: 3024, height: 4032)
        let stops = try XCTUnwrap(BrightnessMatch.stops(frame: frame, photo: photo, context: context))
        XCTAssertEqual(stops, -2, accuracy: 1e-3)
    }

    func testPublishedLuminanceWeights() {
        // Display P3 Y weights 0.2290 / 0.6917 / 0.0793, as research/tests/test_anchor.py checks.
        let w = RGBSpace.displayP3.luminanceWeights
        XCTAssertEqual(w.x, 0.2290, accuracy: 1e-4)
        XCTAssertEqual(w.y, 0.6917, accuracy: 1e-4)
        XCTAssertEqual(w.z, 0.0793, accuracy: 1e-4)
    }
}
