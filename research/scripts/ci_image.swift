// Decode an ordinary image (HEIC, JPEG, PNG) with Core Image into linear Display P3 float32 RGB.
//
// For the photo the iPhone processed itself (#71): the EXIF orientation is applied, so the
// output is upright like ci_linear's, and the long side is scaled down to at most <max-long-side>
// (48MP photos would not fit in memory as float32 otherwise).
//
// Usage: ci_image <in> <out.f32> <max-long-side>
// Writes H*W*3 float32 (row-major, RGB) and prints one JSON line with the size.
import CoreImage
import Foundation

let args = CommandLine.arguments
guard args.count == 4, let maxLong = Double(args[3]) else {
    FileHandle.standardError.write("usage: ci_image <in> <out.f32> <max-long-side>\n".data(using: .utf8)!)
    exit(2)
}
guard var image = CIImage(contentsOf: URL(fileURLWithPath: args[1]), options: [.applyOrientationProperty: true])
else {
    FileHandle.standardError.write("Core Image could not open \(args[1])\n".data(using: .utf8)!)
    exit(1)
}
let long = max(image.extent.width, image.extent.height)
if long > maxLong {
    let scale = CIFilter(name: "CILanczosScaleTransform")!
    scale.setValue(image, forKey: kCIInputImageKey)
    scale.setValue(maxLong / long, forKey: kCIInputScaleKey)
    scale.setValue(1.0, forKey: kCIInputAspectRatioKey)
    image = scale.outputImage!
}
image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))

let rect = image.extent.integral
let w = Int(rect.width), h = Int(rect.height)
let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
let context = CIContext(options: [.workingColorSpace: space])
var rgba = [Float](repeating: 0, count: w * h * 4)
context.render(image, toBitmap: &rgba, rowBytes: w * 16, bounds: rect, format: .RGBAf, colorSpace: space)
var rgb = [Float](repeating: 0, count: w * h * 3)
for i in 0..<(w * h) {
    rgb[i * 3] = rgba[i * 4]
    rgb[i * 3 + 1] = rgba[i * 4 + 1]
    rgb[i * 3 + 2] = rgba[i * 4 + 2]
}
try rgb.withUnsafeBufferPointer { try Data(buffer: $0).write(to: URL(fileURLWithPath: args[2])) }
print(String(data: try JSONSerialization.data(withJSONObject: ["width": w, "height": h]), encoding: .utf8)!)
