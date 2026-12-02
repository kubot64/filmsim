import XCTest
import simd

@testable import FilmSimCore

final class PreviewColorTests: XCTestCase {
    /// Same as PREVIEW_SATURATION in research/filmsim/preview_frame.py (test_preview_saturation_matches_swift).
    func testSaturationIsTheResearchValue() {
        XCTAssertEqual(PreviewColor.saturation, 0.9)
    }

    /// INV-PREVIEW-1: scaling saturation keeps luminance and leaves greys alone, for any colour and
    /// any factor from grey (0) to boosted (1.5).
    func testSaturationKeepsLuminanceAndGreys() {
        var rng = SplitMix64(seed: 21)
        let w = RGBSpace.displayP3.luminanceWeights
        for seed in 0..<2000 {
            let k = Double.random(in: 0...1.5, using: &rng)
            let rgb = SIMD3<Double>(
                Double.random(in: 0...2, using: &rng), Double.random(in: 0...2, using: &rng),
                Double.random(in: 0...2, using: &rng))
            let out = PreviewColor.saturationMatrix(k) * rgb
            XCTAssertEqual((out * w).sum(), (rgb * w).sum(), accuracy: 1e-12, "case \(seed) k=\(k) rgb=\(rgb)")
            let grey = SIMD3<Double>(repeating: rgb.x)
            let g = PreviewColor.saturationMatrix(k) * grey
            for i in 0..<3 { XCTAssertEqual(g[i], grey[i], accuracy: 1e-12, "case \(seed) k=\(k) grey=\(grey)") }
        }
    }

    func testOneIsIdentity() {
        let m = PreviewColor.saturationMatrix(1)
        for i in 0..<3 {
            for j in 0..<3 { XCTAssertEqual(m[j][i], i == j ? 1 : 0, accuracy: 1e-15) }
        }
    }
}
