import CoreGraphics
import CoreImage
import ImageIO

/// 24mm main-camera frame cropped to a `FocalLength`-equivalent 3:2.
public enum SensorCrop {
    public static let wideEquivalentMM = 24.0

    /// Share of the sensor's long side kept for `focalLength`. 1 at 24mm.
    public static func widthFraction(_ focalLength: FocalLength) -> Double {
        min(1, wideEquivalentMM / focalLength.millimeters)
    }

    /// Centered 3:2 crop, the same shape as the frame: landscape, or portrait for a frame taller
    /// than wide. The long side keeps `widthFraction` of itself unless that 3:2 rect would stick
    /// out, in which case it shrinks to fit. Same as `crop_to_focal` in research/filmsim/preview_frame.py.
    /// The front camera's DNG comes already upright, so a portrait shot is a portrait frame (#45).
    public static func rectThreeByTwo(in extent: CGRect, focalLength: FocalLength) -> CGRect {
        let portrait = extent.height > extent.width
        let longSide = portrait ? extent.height : extent.width
        let shortSide = portrait ? extent.width : extent.height
        var keepLong = longSide * CGFloat(widthFraction(focalLength))
        var keepShort = keepLong * 2 / 3
        if keepShort > shortSide {
            keepShort = shortSide
            keepLong = min(longSide, keepShort * 3 / 2)
        }
        let (w, h) = portrait ? (keepShort, keepLong) : (keepLong, keepShort)
        return CGRect(x: extent.midX - w / 2, y: extent.midY - h / 2, width: w, height: h)
    }
}

extension CIImage {
    /// Same framing as `SensorCrop.rectThreeByTwo`, snapped to whole pixels. Crop before turning a
    /// shot upright: the crop follows the buffer's long side either way, but the orientation the
    /// DNG records applies to the buffer as stored.
    public func croppedThreeByTwo(focalLength: FocalLength) -> CIImage {
        let pixels = SensorCrop.rectThreeByTwo(in: extent, focalLength: focalLength).integral.intersection(extent)
        guard pixels.width >= 2, pixels.height >= 2 else { return self }
        return cropped(to: pixels)
    }

    /// Crop the buffer as stored, then apply the shot orientation.
    public func croppedThreeByTwo(focalLength: FocalLength, shot orientation: CGImagePropertyOrientation) -> CIImage {
        croppedThreeByTwo(focalLength: focalLength).oriented(orientation)
    }
}
