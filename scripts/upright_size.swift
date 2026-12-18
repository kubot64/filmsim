// Prints "<width> <height>" for each image as it is shown, after its EXIF orientation is applied.
// `sips` reports the stored pixel size and does not read the orientation of an iPhone HEIC.
//
// Usage: swift scripts/upright_size.swift <image>...
import Foundation
import ImageIO

var failed = false
for path in CommandLine.arguments.dropFirst() {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? Int,
        let height = properties[kCGImagePropertyPixelHeight] as? Int
    else {
        FileHandle.standardError.write(Data("cannot read \(path)\n".utf8))
        failed = true
        continue
    }
    // Orientations 5 to 8 turn the picture a quarter, swapping its sides.
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    print(orientation >= 5 ? "\(height) \(width)" : "\(width) \(height)")
}
exit(failed ? 1 : 0)
