import CoreGraphics
import CoreImage

/// A made-up camera frame for the iOS Simulator, which has no camera.
///
/// The app feeds it to the live preview in place of camera frames, so recipe and look changes can be
/// seen without a phone. It holds a sky gradient on top, colour patches in the middle and a grey ramp
/// at the bottom, as seen in the portrait preview. It is returned in the sensor-native orientation
/// the camera delivers (`PreviewGeometry` turns frames 90° clockwise into the portrait view).
public enum SimulatorScene {
    /// Long side of the frame in pixels. Large enough for the 35mm crop to fill a phone screen.
    public static let longSide = 2_016.0

    /// Patch colours as sRGB codes, 6 columns by 4 rows, chosen to spread over hue, saturation and
    /// lightness like a colour chart: two skin tones, sky, foliage, primaries and a grey row.
    // swift-format-ignore
    static let patches: [[(Double, Double, Double)]] = [
        [(115, 82, 68), (194, 150, 130), (98, 122, 157), (87, 108, 67), (133, 128, 177), (103, 189, 170)],
        [(214, 126, 44), (80, 91, 166), (193, 90, 99), (94, 60, 108), (157, 188, 64), (224, 163, 46)],
        [(56, 61, 150), (70, 148, 73), (175, 54, 60), (231, 199, 31), (187, 86, 149), (8, 133, 161)],
        [(243, 243, 242), (200, 200, 200), (160, 160, 160), (122, 122, 121), (85, 85, 85), (52, 52, 52)],
    ]

    /// The frame for a sensor whose unrotated width/height is `sensorAspect`, with its origin at zero.
    public static func image(sensorAspect: Double = PreviewGeometry.defaultSensorAspect) -> CIImage {
        let aspect = sensorAspect.isFinite && sensorAspect > 0 ? sensorAspect : PreviewGeometry.defaultSensorAspect
        // Drawn upright in the portrait view (y up), then turned into the sensor-native frame.
        let width = (longSide / aspect).rounded()
        let height = longSide
        let portrait = portraitScene(width: width, height: height)
        let sensor = portrait.oriented(.left)
        return sensor.transformed(by: CGAffineTransform(translationX: -sensor.extent.minX, y: -sensor.extent.minY))
    }

    private static func portraitScene(width: Double, height: Double) -> CIImage {
        let skyBottom = height * 0.68
        let rampTop = height * 0.14
        let sky = linearGradient(
            from: CGPoint(x: 0, y: height), CIColor(red: 0.20, green: 0.42, blue: 0.78),
            to: CGPoint(x: 0, y: skyBottom), CIColor(red: 0.78, green: 0.86, blue: 0.93)
        ).cropped(to: CGRect(x: 0, y: skyBottom, width: width, height: height - skyBottom))
        let ramp = linearGradient(
            from: CGPoint(x: 0, y: 0), CIColor(red: 0, green: 0, blue: 0),
            to: CGPoint(x: width, y: 0), CIColor(red: 1, green: 1, blue: 1)
        ).cropped(to: CGRect(x: 0, y: 0, width: width, height: rampTop))

        var scene = CIImage(color: CIColor(red: 0.12, green: 0.12, blue: 0.12))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        scene = sky.composited(over: scene)
        scene = ramp.composited(over: scene)

        let rows = patches.count
        let columns = patches[0].count
        let gap = width * 0.015
        let cell = (width - gap * Double(columns + 1)) / Double(columns)
        let gridHeight = cell * Double(rows) + gap * Double(rows - 1)
        let gridTop = (skyBottom + rampTop + gridHeight) / 2
        for (row, colours) in patches.enumerated() {
            for (column, rgb) in colours.enumerated() {
                let rect = CGRect(
                    x: gap + Double(column) * (cell + gap),
                    y: gridTop - Double(row + 1) * cell - Double(row) * gap,
                    width: cell,
                    height: cell
                )
                let colour = CIColor(red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255)
                scene = CIImage(color: colour).cropped(to: rect).composited(over: scene)
            }
        }
        return scene.cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private static func linearGradient(from p0: CGPoint, _ c0: CIColor, to p1: CGPoint, _ c1: CIColor) -> CIImage {
        let filter = CIFilter(
            name: "CILinearGradient",
            parameters: [
                "inputPoint0": CIVector(cgPoint: p0),
                "inputPoint1": CIVector(cgPoint: p1),
                "inputColor0": c0,
                "inputColor1": c1
            ])
        return filter?.outputImage ?? CIImage(color: c0)
    }
}
