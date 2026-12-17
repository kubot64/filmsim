import CoreImage
import Foundation
import simd

/// What the live preview does to the camera frame before the look, so it looks more like the
/// photo (#92). Same as PREVIEW_SATURATION and `scale_saturation` in research/filmsim/preview_frame.py.
///
/// The iPhone's video is more saturated than the RAW develop. The photo's colour stays as the look
/// makes it (ADR 0001), so it is the preview that moves. White balance differs with the light
/// (research/notes/preview-vs-photo-match.md) and is left as it is.
public enum PreviewColor {
    /// The frame's saturation is scaled by this.
    public static let saturation = 0.9

    /// Linear RGB in `space` moved towards (k < 1) or away from the grey of its own luminance:
    /// `y + (rgb - y) * k`. Greys and luminance stay.
    public static func saturationMatrix(_ k: Double, space: RGBSpace = .displayP3) -> double3x3 {
        let w = space.luminanceWeights
        let rest = 1 - k
        func column(_ j: Int) -> SIMD3<Double> {
            var c = SIMD3<Double>(repeating: rest * w[j])
            c[j] += k
            return c
        }
        return double3x3(columns: (column(0), column(1), column(2)))
    }

    private static let defaultVectors = ColorMatrixVectors.contributions(saturationMatrix(saturation), gains: [1, 1, 1])

    /// `frame` (linear P3, the working space) with `saturation` applied.
    public static func apply(to frame: CIImage) -> CIImage {
        frame.applyingFilter("CIColorMatrix", parameters: defaultVectors.ciColorMatrixParameters)
    }
}
