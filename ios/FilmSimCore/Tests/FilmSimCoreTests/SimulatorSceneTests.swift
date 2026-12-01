import CoreImage
import XCTest

@testable import FilmSimCore

final class SimulatorSceneTests: XCTestCase {
    /// The frame is landscape like the camera's, starts at the origin and has the sensor's aspect.
    func testFrameHasSensorAspectAndOrigin() {
        for aspect in [4.0 / 3.0, 3.0 / 2.0, 16.0 / 9.0] {
            let extent = SimulatorScene.image(sensorAspect: aspect).extent
            XCTAssertEqual(extent.origin, .zero, "aspect=\(aspect)")
            XCTAssertEqual(extent.width, SimulatorScene.longSide, "aspect=\(aspect)")
            XCTAssertEqual(extent.width / extent.height, aspect, accuracy: 1e-3, "aspect=\(aspect)")
        }
        // Unusable aspects fall back to the default instead of giving an empty frame.
        for aspect in [0, -1, .infinity, .nan] {
            XCTAssertEqual(
                SimulatorScene.image(sensorAspect: aspect).extent, SimulatorScene.image().extent, "aspect=\(aspect)")
        }
    }

    /// Through the live preview's turn, the sky is on top and the grey ramp runs dark to light
    /// from left to right along the bottom.
    func testPreviewShowsSkyOnTopAndRampAtBottom() {
        let size = CGSize(width: 200, height: 300)
        let preview = SimulatorScene.image().livePreviewFrame(focalLength: .mm24, filling: size)
        // CIImage y runs bottom to top.
        let top = pixel(preview, at: CGPoint(x: 100, y: 295))
        let bottomLeft = pixel(preview, at: CGPoint(x: 15, y: 5))
        let bottomRight = pixel(preview, at: CGPoint(x: 185, y: 5))
        XCTAssertGreaterThan(top.b, top.r + 0.2, "top=\(top)")
        XCTAssertLessThan(bottomLeft.g, 0.2, "bottomLeft=\(bottomLeft)")
        XCTAssertGreaterThan(bottomRight.g, 0.8, "bottomRight=\(bottomRight)")
    }

    private func pixel(_ image: CIImage, at point: CGPoint) -> (r: Double, g: Double, b: Double) {
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var rgba = [Float](repeating: 0, count: 4)
        context.render(
            image,
            toBitmap: &rgba,
            rowBytes: 16,
            bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
            format: .RGBAf,
            colorSpace: nil
        )
        return (Double(rgba[0]), Double(rgba[1]), Double(rgba[2]))
    }
}
