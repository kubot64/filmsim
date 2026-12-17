import Foundation
import ImageIO

/// Builds the ImageIO properties dictionary written into developed HEIC files.
///
/// Carries over the original capture EXIF, GPS, and descriptive TIFF fields from the source DNG,
/// strips orientation and stale raw-dimension/color tags that no longer apply after cropping and
/// upright rotation, and records FilmSim's software string, exposure compensation, and cropped
/// 35mm-equivalent focal length.
public enum PhotoMetadata {
    private static let copiedTIFFKeys: [CFString] = [
        kCGImagePropertyTIFFMake,
        kCGImagePropertyTIFFModel,
        kCGImagePropertyTIFFDateTime,
        kCGImagePropertyTIFFArtist,
        kCGImagePropertyTIFFCopyright
    ]

    private static let strippedExifKeys: [CFString] = [
        kCGImagePropertyExifPixelXDimension,
        kCGImagePropertyExifPixelYDimension,
        kCGImagePropertyExifDigitalZoomRatio,
        kCGImagePropertyExifColorSpace
    ]

    /// Reads top-level and nested image properties from `data` (e.g., a source DNG).
    public static func sourceProperties(from data: Data) -> [String: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else {
            return [:]
        }
        return properties
    }

    /// Merges capture metadata from `source` with FilmSim's render settings for HEIC output.
    public static func heicProperties(
        from source: [String: Any],
        software: String,
        exposureCompensation: Double,
        focalLength: FocalLength,
        compressionQuality: Double = 0.95
    ) -> [String: Any] {
        var tiff: [String: Any] = [:]
        if let sourceTIFF = source[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            for key in copiedTIFFKeys {
                let name = key as String
                if let value = sourceTIFF[name] {
                    tiff[name] = value
                }
            }
        }
        tiff[kCGImagePropertyTIFFSoftware as String] = software

        var exif = source[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        for key in strippedExifKeys {
            exif.removeValue(forKey: key as String)
        }
        // The dial's value. The DNG records ±0: the camera was not asked for it (#65).
        exif[kCGImagePropertyExifExposureBiasValue as String] = exposureCompensation
        exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] = focalLength.rawValue

        var result: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: compressionQuality,
            kCGImagePropertyTIFFDictionary as String: tiff,
            kCGImagePropertyExifDictionary as String: exif
        ]
        if let gps = source[kCGImagePropertyGPSDictionary as String] as? [String: Any], !gps.isEmpty {
            result[kCGImagePropertyGPSDictionary as String] = gps
        }
        return result
    }
}
