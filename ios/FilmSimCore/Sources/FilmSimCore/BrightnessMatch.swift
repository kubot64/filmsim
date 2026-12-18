import CoreImage
import Foundation

/// Brings the photo to the live preview's brightness (#92, ADR 0012). At the shutter, the median
/// brightness of the preview frame and of the developed linear photo are compared, and the photo
/// gets the difference in stops. Same as `match_stops` in research/filmsim/preview_frame.py.
///
/// The preview frame is the iPhone's video, which keeps night scenes dark and lifts dim indoor
/// ones; the RAW develop applies the DNG's BaselineExposure in full and does the opposite
/// (research/notes/preview-vs-photo-ev.md). Matching the medians makes the photo look like what
/// was on screen.
public enum BrightnessMatch {
    /// The photo moves by at most this many stops either way (`MATCH_LIMIT_STOPS`).
    public static let limitStops = 4.0
    /// Block grid, short side x long side (`MATCH_GRID`).
    public static let grid = (short: 48, long: 64)
    /// Images are scaled to this long side before the block means, so a 12MP photo costs little.
    /// The research side takes block means of the full image; on the 18 iPhone pairs of
    /// research/notes/preview-vs-photo-ev.md, scaling first moved the result by 0.016 stop at most.
    static let sampleLongSide: CGFloat = 256

    /// Stops to add to the photo. 0 when either is black.
    public static func stops(frameMedian: Double, photoMedian: Double) -> Double {
        guard frameMedian > 0, photoMedian > 0 else { return 0 }
        return min(max(log2(frameMedian / photoMedian), -limitStops), limitStops)
    }

    /// Stops to add to `photo` (developed linear) to match `frame` (the preview frame). Nil when
    /// either cannot be measured. Both are measured in `context`'s working space, linear P3.
    public static func stops(frame: CIImage, photo: CIImage, context: CIContext) -> Double? {
        guard let f = medianLuminance(of: frame, context: context),
            let p = medianLuminance(of: photo, context: context)
        else { return nil }
        return stops(frameMedian: f, photoMedian: p)
    }

    /// Median of block-mean CIE Y over the image, in linear Display P3.
    public static func medianLuminance(of image: CIImage, context: CIContext) -> Double? {
        let extent = image.extent
        guard extent.width >= 2, extent.height >= 2, extent.width.isFinite, extent.height.isFinite else { return nil }
        let scale = min(1, sampleLongSide / max(extent.width, extent.height))
        let width = max(2, Int((extent.width * scale).rounded(.down)))
        let height = max(2, Int((extent.height * scale).rounded(.down)))
        let origin = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let scaled = origin.clampedToExtent()
            .applyingFilter(
                "CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
        var rgba = [Float](repeating: 0, count: width * height * 4)
        context.render(
            scaled, toBitmap: &rgba, rowBytes: width * 16,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        let w = RGBSpace.displayP3.luminanceWeights
        let y = (0..<(width * height)).map { i in
            Double(rgba[i * 4]) * w.x + Double(rgba[i * 4 + 1]) * w.y + Double(rgba[i * 4 + 2]) * w.z
        }
        let (rows, columns) = height <= width ? (grid.short, grid.long) : (grid.long, grid.short)
        return median(
            blockMeans(y, width: width, height: height, rows: min(rows, height), columns: min(columns, width)))
    }

    /// Row-major `values` (`width` x `height`) averaged over a rows x columns grid, cells split as
    /// evenly as they can. Same as `block_means` in research/filmsim/preview_frame.py.
    public static func blockMeans(_ values: [Double], width: Int, height: Int, rows: Int, columns: Int) -> [Double] {
        guard width > 0, height > 0, rows > 0, columns > 0, rows <= height, columns <= width,
            values.count >= width * height
        else { return [] }
        let rowStarts = (0...rows).map { $0 * height / rows }
        let columnStarts = (0...columns).map { $0 * width / columns }
        var out: [Double] = []
        out.reserveCapacity(rows * columns)
        for r in 0..<rows {
            for c in 0..<columns {
                var sum = 0.0
                for y in rowStarts[r]..<rowStarts[r + 1] {
                    for x in columnStarts[c]..<columnStarts[c + 1] { sum += values[y * width + x] }
                }
                let count = (rowStarts[r + 1] - rowStarts[r]) * (columnStarts[c + 1] - columnStarts[c])
                out.append(sum / Double(count))
            }
        }
        return out
    }

    /// The middle value, or the mean of the two middle ones, like `numpy.median`.
    public static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }
}
