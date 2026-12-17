import CoreImage
import XCTest

@testable import FilmSimCore

final class GrainTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    private func renderNoise(extent: CGRect, size: GrainSize, offset: CGPoint) throws -> [Double] {
        let image = try XCTUnwrap(Grain.noiseImage(extent: extent, size: size, noiseOffset: offset))
        let width = Int(extent.width)
        let height = Int(extent.height)
        var rgba = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &rgba, rowBytes: width * 16, bounds: extent, format: .RGBAf, colorSpace: nil)
        return stride(from: 0, to: rgba.count, by: 4).map { Double(rgba[$0]) }
    }

    func testUnitNoiseGainMatchesScipyKernel() {
        // scipy.ndimage.gaussian_filter, truncate=4, separable, on uniform[-0.5, 0.5].
        XCTAssertEqual(Grain.unitNoiseGain(sigma: 0.6), 6.991621, accuracy: 1e-4)
        XCTAssertEqual(Grain.unitNoiseGain(sigma: 1.1), 13.507091, accuracy: 1e-4)
    }

    func testRandomOffsetReturnsIntegerCoordinatesAndVaries() {
        let offsets = (0..<16).map { _ in Grain.randomOffset() }
        for offset in offsets {
            XCTAssertEqual(offset.x, offset.x.rounded())
            XCTAssertEqual(offset.y, offset.y.rounded())
        }
        XCTAssertGreaterThan(Set(offsets.map { "\(Int($0.x)),\(Int($0.y))" }).count, 1)
    }

    func testDifferentNoiseOffsetsProduceDifferentNoise() throws {
        let extent = CGRect(x: 0, y: 0, width: 32, height: 32)
        let zeroA = try renderNoise(extent: extent, size: .small, offset: .zero)
        let zeroB = try renderNoise(extent: extent, size: .small, offset: .zero)
        let shifted = try renderNoise(extent: extent, size: .small, offset: CGPoint(x: 137, y: -251))
        XCTAssertEqual(zeroA, zeroB)
        XCTAssertNotEqual(zeroA, shifted)
    }

    func testShiftedNoisePreservesMeanAndStd() throws {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 128)
        let shiftedOffset = CGPoint(x: 513, y: -749)
        for size in GrainSize.allCases {
            let base = try renderNoise(extent: extent, size: size, offset: .zero)
            let shifted = try renderNoise(extent: extent, size: size, offset: shiftedOffset)
            let (baseMean, baseStd) = meanAndStd(base)
            let (shiftedMean, shiftedStd) = meanAndStd(shifted)
            XCTAssertEqual(shiftedMean, baseMean, accuracy: 0.15, "size=\(size)")
            XCTAssertEqual(baseStd, 1.0, accuracy: 0.15, "size=\(size)")
            XCTAssertEqual(shiftedStd, baseStd, accuracy: 0.1, "size=\(size)")
        }
    }

    private func meanAndStd(_ values: [Double]) -> (Double, Double) {
        let n = Double(values.count)
        let mean = values.reduce(0, +) / n
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n
        return (mean, variance.squareRoot())
    }
}
