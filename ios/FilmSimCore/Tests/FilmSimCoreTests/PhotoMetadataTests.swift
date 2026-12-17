import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import FilmSimCore

final class PhotoMetadataTests: XCTestCase {
    func testHeicPropertiesPreservesExifTiffAndGPSAndOverwritesShotFields() {
        let source: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyPixelWidth as String: 4032,
            kCGImagePropertyPixelHeight as String: 3024,
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone 15 Pro Max",
                kCGImagePropertyTIFFDateTime as String: "2026:12:17 14:30:00",
                kCGImagePropertyTIFFArtist as String: "Takashi",
                kCGImagePropertyTIFFCopyright as String: "Copyright",
                kCGImagePropertyTIFFSoftware as String: "26.6.2",
                kCGImagePropertyTIFFOrientation as String: 6,
                kCGImagePropertyTIFFPhotometricInterpretation as String: 32803
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2026:12:17 14:30:00",
                kCGImagePropertyExifOffsetTimeOriginal as String: "+09:00",
                kCGImagePropertyExifExposureTime as String: 0.008,
                kCGImagePropertyExifFNumber as String: 1.78,
                kCGImagePropertyExifISOSpeedRatings as String: [64],
                kCGImagePropertyExifLensModel as String: "iPhone 15 Pro Max back camera 6.765mm f/1.78",
                kCGImagePropertyExifExposureBiasValue as String: 0.0,
                kCGImagePropertyExifFocalLenIn35mmFilm as String: 24,
                kCGImagePropertyExifPixelXDimension as String: 4032,
                kCGImagePropertyExifPixelYDimension as String: 3024,
                kCGImagePropertyExifDigitalZoomRatio as String: 1.5,
                kCGImagePropertyExifColorSpace as String: 65535
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 35.6812,
                kCGImagePropertyGPSLongitude as String: 139.7671
            ]
        ]

        let merged = PhotoMetadata.heicProperties(
            from: source,
            software: "FilmSim abc1234",
            exposureCompensation: -2.0 / 3.0,
            focalLength: .mm35
        )

        XCTAssertNil(merged[kCGImagePropertyOrientation as String])
        XCTAssertNil(merged[kCGImagePropertyPixelWidth as String])
        XCTAssertEqual(merged[kCGImageDestinationLossyCompressionQuality as String] as? Double, 0.95)

        let tiff = merged[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFMake as String] as? String, "Apple")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFModel as String] as? String, "iPhone 15 Pro Max")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFDateTime as String] as? String, "2026:12:17 14:30:00")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFArtist as String] as? String, "Takashi")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFCopyright as String] as? String, "Copyright")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFSoftware as String] as? String, "FilmSim abc1234")
        XCTAssertNil(tiff?[kCGImagePropertyTIFFOrientation as String])
        XCTAssertNil(tiff?[kCGImagePropertyTIFFPhotometricInterpretation as String])

        let exif = merged[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2026:12:17 14:30:00")
        XCTAssertEqual(exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String, "+09:00")
        XCTAssertEqual(exif?[kCGImagePropertyExifExposureTime as String] as? Double, 0.008)
        XCTAssertEqual(exif?[kCGImagePropertyExifFNumber as String] as? Double, 1.78)
        XCTAssertEqual(exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [Int], [64])
        XCTAssertEqual(
            exif?[kCGImagePropertyExifLensModel as String] as? String,
            "iPhone 15 Pro Max back camera 6.765mm f/1.78"
        )
        XCTAssertEqual(
            exif?[kCGImagePropertyExifExposureBiasValue as String] as? Double ?? .nan, -2.0 / 3.0, accuracy: 1e-12
        )
        XCTAssertEqual(exif?[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? Int, 35)
        XCTAssertNil(exif?[kCGImagePropertyExifPixelXDimension as String])
        XCTAssertNil(exif?[kCGImagePropertyExifPixelYDimension as String])
        XCTAssertNil(exif?[kCGImagePropertyExifDigitalZoomRatio as String])
        XCTAssertNil(exif?[kCGImagePropertyExifColorSpace as String])

        let gps = merged[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        XCTAssertEqual(gps?[kCGImagePropertyGPSLatitude as String] as? Double, 35.6812)
        XCTAssertEqual(gps?[kCGImagePropertyGPSLongitude as String] as? Double, 139.7671)
    }

    func testHeicPropertiesHandlesEmptySourceAndAllFocalLengths() {
        for focal in FocalLength.allCases {
            let props = PhotoMetadata.heicProperties(
                from: [:],
                software: "FilmSim dev",
                exposureCompensation: 1.0,
                focalLength: focal
            )
            XCTAssertNil(props[kCGImagePropertyGPSDictionary as String])
            let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
            XCTAssertEqual(tiff?[kCGImagePropertyTIFFSoftware as String] as? String, "FilmSim dev")
            let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
            XCTAssertEqual(exif?[kCGImagePropertyExifExposureBiasValue as String] as? Double, 1.0)
            XCTAssertEqual(exif?[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? Int, focal.rawValue)
        }
    }

    func testHeicRoundTripRetainsMetadata() throws {
        let pixels = [UInt8](repeating: 128, count: 4 * 4 * 4)
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let cg = CGImage(
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: 16,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!

        let source: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple"
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2026:12:17 09:00:00",
                kCGImagePropertyExifFNumber as String: 1.78
            ]
        ]
        let props = PhotoMetadata.heicProperties(
            from: source,
            software: "FilmSim test",
            exposureCompensation: 0.5,
            focalLength: .mm28
        )

        let data = NSMutableData()
        guard
            let dest = CGImageDestinationCreateWithData(
                data as CFMutableData, UTType.heic.identifier as CFString, 1, nil
            )
        else {
            throw XCTSkip("HEIC encoding is unavailable on this host")
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let decoded = PhotoMetadata.sourceProperties(from: data as Data)
        let tiff = decoded[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = decoded[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFMake as String] as? String, "Apple")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFSoftware as String] as? String, "FilmSim test")
        XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2026:12:17 09:00:00")
        XCTAssertEqual(exif?[kCGImagePropertyExifFNumber as String] as? Double ?? .nan, 1.78, accuracy: 0.01)
        XCTAssertEqual(exif?[kCGImagePropertyExifExposureBiasValue as String] as? Double ?? .nan, 0.5, accuracy: 0.01)
        XCTAssertEqual(exif?[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? Int, 28)
    }
}
