import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Core Image chain mirroring research/filmsim/pipeline.py.
///
/// linear P3 → WB and exposure → P3→F-Gamut → F-Log2 → official LUT → highlight shoulder → warm hue (Provia) → tone → grain.
/// The LUT is indexed by the F-Log2 code values themselves (`CIColorCube`, no color-space
/// conversion). Its output is BT.709-gamma codes; the caller tags them as sRGB and does
/// not convert again.
public struct Pipeline {
    public struct Kernels {
        public let flog2: CIColorKernel
        public let shoulder: CIColorKernel
        public let warmHue: CIColorKernel
        public let tone: CIColorKernel
        public let grain: CIColorKernel

        /// Loads kernels from the app's default.metallib. The .metal file lives in the app
        /// target because CI kernels need `-fcikernel`.
        public static func load(bundle: Bundle = .main) throws -> Kernels {
            guard let url = bundle.url(forResource: "default", withExtension: "metallib") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let data = try Data(contentsOf: url)
            return Kernels(
                flog2: try CIColorKernel(functionName: "flog2Encode", fromMetalLibraryData: data),
                shoulder: try CIColorKernel(functionName: "xSeriesShoulder", fromMetalLibraryData: data),
                warmHue: try CIColorKernel(functionName: "xSeriesWarmHue", fromMetalLibraryData: data),
                tone: try CIColorKernel(functionName: "toneCurve", fromMetalLibraryData: data),
                grain: try CIColorKernel(functionName: "grainApply", fromMetalLibraryData: data)
            )
        }
    }

    public let kernels: Kernels
    public let luts: [FilmSimulation: CubeLUT]
    /// LUTs the user imported, by `ImportedLUT` name.
    public let importedLUTs: [String: CubeLUT]

    public init(kernels: Kernels, luts: [FilmSimulation: CubeLUT], importedLUTs: [String: CubeLUT] = [:]) {
        self.kernels = kernels
        self.luts = luts
        self.importedLUTs = importedLUTs
    }

    /// Linear multipliers applied before the gamut matrix: the WB shift, the recipe's brightness
    /// and the capture-time `exposureCompensation` (EV). Same as the gains in `render` in
    /// research/filmsim/pipeline.py.
    public static func inputGains(recipe: Recipe, exposureCompensation: Double) -> SIMD3<Double> {
        recipe.wbGains * pow(2, recipe.exposureEV + exposureCompensation)
    }

    /// `exposureCompensation` is the shot's capture-time compensation in EV (`ExposureCompensation`).
    /// `grainPixelScale` multiplies the grain sigma. Pass the CIRAWFilter scale used for
    /// a preview so grain stays the same size relative to the frame.
    /// `grainOffset` fixes the grain pattern when passed explicitly (e.g., in tests); nil draws a
    /// random offset per render.
    public func render(
        _ linear: CIImage,
        recipe: Recipe,
        exposureCompensation: Double = 0,
        grainPixelScale: Double = 1,
        grainOffset: CGPoint? = nil
    ) -> CIImage? {
        guard let look = ResolvedLook.resolve(recipe, builtIn: luts, imported: importedLUTs) else { return nil }
        let lut = look.lut

        let gains = Self.inputGains(recipe: recipe, exposureCompensation: exposureCompensation)
        let m = RGBSpace.conversion(from: .displayP3, to: .fGamut)
        let c = ColorMatrixVectors.contributions(m, gains: gains)
        let matrixed = linear.applyingFilter("CIColorMatrix", parameters: c.ciColorMatrixParameters)

        guard let logImage = kernels.flog2.apply(extent: matrixed.extent, arguments: [matrixed]) else {
            return nil
        }

        let cube = CIFilter.colorCube()
        cube.inputImage = logImage
        cube.cubeDimension = Float(lut.size)
        cube.cubeData = lut.rgbaData
        guard var out = cube.outputImage else { return nil }

        if look.xSeriesShoulder {
            out = HighlightShoulder.apply(to: out, kernel: kernels.shoulder)
        }
        if look.warmHue {
            out = WarmHue.apply(to: out, kernel: kernels.warmHue)
        }
        out = ToneCurve.apply(to: out, highlight: recipe.highlight, shadow: recipe.shadow, kernel: kernels.tone)
        out = Grain.apply(
            to: out,
            strength: recipe.grainStrength,
            size: recipe.grainSize,
            pixelScale: grainPixelScale,
            noiseOffset: grainOffset ?? Grain.randomOffset(),
            kernel: kernels.grain
        )
        return out
    }
}
