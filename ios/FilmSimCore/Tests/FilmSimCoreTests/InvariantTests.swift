import XCTest

@testable import FilmSimCore

/// Property tests: rules that must hold for every input. Most throw thousands of random inputs
/// at the rule instead of a few hand-picked ones; their seeds are fixed in the source, so a
/// failure reproduces exactly, and its message names the failing input. The F-Log2 seam test
/// has no random inputs: it checks the datasheet constants where the two pieces meet.
final class InvariantTests: XCTestCase {
    private let cases = 5_000

    // MARK: - FLog2

    /// The datasheet's six-digit constants leave the linear piece 3.5e-8 above the log piece at
    /// cut1. Codes in that sliver decode through the log piece, so x just below cut1 comes back
    /// about 4e-9 off. Far below one 16-bit step (1.5e-5), but it bounds what "exact" can mean.
    private let seamStep = FLog2.e * FLog2.cut1 + FLog2.f - FLog2.encode(FLog2.cut1)

    /// INV-FLOG2-1: decode(encode(x)) == x for any scene-linear x the camera can see.
    func testFLog2RoundTripsEverywhere() {
        var rng = SplitMix64(seed: 1)
        let edges = [0, FLog2.cut1, FLog2.cut1.nextDown, 0.18, 0.90, 16]
        for x in edges + (0..<cases).map({ _ in Double.random(in: 0...16, using: &rng) }) {
            XCTAssertEqual(FLog2.decode(FLog2.encode(x)), x, accuracy: 1e-8, "x=\(x)")
        }
    }

    /// INV-FLOG2-2: brighter in, brighter out. A dip would reverse a gradient in the LUT.
    /// Each piece is strictly increasing; across cut1 the only drop is `seamStep`.
    func testFLog2IsStrictlyIncreasing() {
        var rng = SplitMix64(seed: 2)
        for _ in 0..<cases {
            let a = Double.random(in: 0...16, using: &rng)
            let b = Double.random(in: 0...16, using: &rng)
            guard a != b else { continue }
            let (lo, hi) = (min(a, b), max(a, b))
            if (lo < FLog2.cut1) == (hi < FLog2.cut1) {
                XCTAssertLessThan(FLog2.encode(lo), FLog2.encode(hi), "lo=\(lo) hi=\(hi)")
            } else {
                XCTAssertLessThanOrEqual(FLog2.encode(lo), FLog2.encode(hi) + seamStep, "lo=\(lo) hi=\(hi)")
            }
        }
    }

    /// INV-FLOG2-3: the pieces meet with only the datasheet's rounding step (`seamStep`, linear
    /// side higher), and cut2 is where cut1 lands on the log side. Codes from cut2 up to cut2 +
    /// seamStep come from both pieces; decode takes them as log, so x just below cut1 comes back
    /// through the other piece, about 4e-9 off, inside the round trip's 1e-8 tolerance.
    func testFLog2PiecesJoin() {
        XCTAssertGreaterThan(seamStep, 0)
        XCTAssertLessThan(seamStep, 1e-7)
        XCTAssertEqual(FLog2.encode(FLog2.cut1), FLog2.cut2, accuracy: 1e-9)
    }

    // MARK: - ExposureCompensation

    /// INV-EV-1: any number of dial turns stays within ±3 EV.
    /// INV-EV-2: the result is on the 1/3-stop grid.
    func testSteppingStaysInRangeAndOnTheGrid() {
        var rng = SplitMix64(seed: 3)
        for seed in 0..<cases {
            var ev: Float = 0
            for _ in 0..<Int.random(in: 1...30, using: &rng) {
                ev = ExposureCompensation.stepped(ev, by: Int.random(in: -5...5, using: &rng))
                XCTAssertLessThanOrEqual(abs(ev), ExposureCompensation.limitEV, "case \(seed)")
                XCTAssertEqual(ev * 3, (ev * 3).rounded(), accuracy: 1e-4, "case \(seed) ev=\(ev)")
            }
        }
    }

    /// INV-EV-3: the capture-time compensation renders like the same number of stops of brightness
    /// (`Recipe.exposureEV`), whatever the recipe (#65).
    func testCompensationActsLikeBrightness() {
        var rng = SplitMix64(seed: 13)
        for seed in 0..<cases {
            var recipe = randomRecipe(&rng)
            let thirds = ExposureCompensation.dialThirds.randomElement(using: &rng)!
            let ev = Double(ExposureCompensation.ev(thirds: thirds))
            let compensated = Pipeline.inputGains(recipe: recipe, exposureCompensation: ev)
            recipe.exposureEV += ev
            let folded = Pipeline.inputGains(recipe: recipe, exposureCompensation: 0)
            for i in 0..<3 {
                XCTAssertEqual(
                    compensated[i], folded[i], accuracy: 1e-12 * folded[i], "case \(seed) ev=\(ev) \(recipe)")
            }
        }
    }

    // MARK: - Recipe

    private static let lutNames: [String?] = [nil, "", "My LUT", "夕方 の 色", "🎞️ film", #"quote " and \ slash"#]

    /// Any recipe the develop screen can make, and values between its steps.
    private func randomRecipe(_ rng: inout SplitMix64) -> Recipe {
        var r = Recipe()
        r.filmSimulation = FilmSimulation.allCases.randomElement(using: &rng)!
        r.importedLUT = Self.lutNames.randomElement(using: &rng)!
        r.exposureEV = Double.random(in: -3...3, using: &rng)
        r.wbShiftR = Double.random(in: -9...9, using: &rng)
        r.wbShiftB = Double.random(in: -9...9, using: &rng)
        r.highlight = Double.random(in: -2...4, using: &rng)
        r.shadow = Double.random(in: -2...4, using: &rng)
        r.grainStrength = GrainStrength.allCases.randomElement(using: &rng)!
        r.grainSize = GrainSize.allCases.randomElement(using: &rng)!
        return r
    }

    /// INV-RECIPE-1: any recipe reads back unchanged after it is saved.
    func testAnyRecipeSurvivesSaving() {
        var rng = SplitMix64(seed: 4)
        for seed in 0..<cases {
            let r = randomRecipe(&rng)
            XCTAssertEqual(Recipe.decoded(from: r.encoded), r, "case \(seed): \(r)")
        }
    }

    // MARK: - RecipeBook

    /// INV-BOOK-1: whatever the user did to the saved recipes (import, rename and delete LUTs,
    /// change, rename, duplicate, hide/unhide, reorder and select recipes, in any order), the book
    /// reads back with the same recipes, names, order and selection.
    func testAnyRecipeBookSurvivesSaving() {
        var rng = SplitMix64(seed: 5)
        let luts = ["Kodak", "FLog2_to_ETERNA", "夕方 の 色", #"quote " and \ slash"#]
        let names = ["", "   ", "夜", " お気に入り ", "ナチュラル コピー"]
        for seed in 0..<cases {
            var book = RecipeBook.initial(migrating: Bool.random(using: &rng) ? randomRecipe(&rng) : nil)
            var steps: [String] = []
            for _ in 0..<Int.random(in: 0...12, using: &rng) {
                let lut = luts.randomElement(using: &rng)!
                switch Int.random(in: 0..<9, using: &rng) {
                case 0:
                    book.addImportedLUT(named: lut, displayName: "\(lut) \(seed)")
                    steps.append("add \(lut)")
                case 1:
                    book.renameImportedLUT(named: lut, from: "\(lut) \(seed)", to: "renamed \(lut)")
                    steps.append("renameLUT \(lut)")
                case 2:
                    book.removeImportedLUT(named: lut, available: FilmSimulation.allCases)
                    steps.append("remove \(lut)")
                case 3:
                    book.updateSelected(randomRecipe(&rng))
                    steps.append("update")
                case 4:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    let name = names.randomElement(using: &rng)!
                    book.rename(id, to: name)
                    steps.append("rename \(name)")
                case 5:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    book.duplicate(id)
                    steps.append("duplicate")
                case 6:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    let hide = Bool.random(using: &rng)
                    book.setHidden(id, hide)
                    steps.append("hide \(hide)")
                case 7 where !book.visible.isEmpty:
                    let src = Int.random(in: 0..<book.visible.count, using: &rng)
                    let dst = Int.random(in: 0...book.visible.count, using: &rng)
                    book.moveVisible(fromOffsets: IndexSet(integer: src), toOffset: dst)
                    steps.append("move \(src)->\(dst)")
                default:
                    book.select(book.recipes.randomElement(using: &rng)!.id)
                    steps.append("select")
                }
            }
            let back = RecipeBook.decoded(from: book.encoded)
            XCTAssertEqual(back, book, "case \(seed): \(steps)")
            XCTAssertEqual(back.recipes.map(\.name), book.recipes.map(\.name), "case \(seed): \(steps)")
            XCTAssertEqual(back.selected.id, book.selected.id, "case \(seed): \(steps)")
        }
    }

    /// INV-BOOK-2: whatever the user did to the saved recipes, after the next launch every imported
    /// LUT has a recipe that uses it (#88). Hidden recipes still satisfy this rule: hiding a LUT's
    /// recipes is the user's choice, so launch does not add a duplicate recipe.
    func testEveryImportedLUTHasARecipeAfterLaunch() {
        var rng = SplitMix64(seed: 7)
        let luts = ["Kodak", "Agfa", "夕方 の 色"]
        let names = ["", "別名", " 夕方 "]
        for seed in 0..<cases {
            var book = RecipeBook.initial()
            var imported: [String] = []
            var steps: [String] = []
            for _ in 0..<Int.random(in: 0...12, using: &rng) {
                let lut = luts.randomElement(using: &rng)!
                switch Int.random(in: 0..<9, using: &rng) {
                case 0:
                    book.addImportedLUT(named: lut, displayName: lut)
                    if !imported.contains(lut) { imported.append(lut) }
                    steps.append("add \(lut)")
                case 1:
                    book.renameImportedLUT(named: lut, from: lut, to: "renamed \(lut)")
                    steps.append("renameLUT \(lut)")
                case 2:
                    book.removeImportedLUT(named: lut, available: FilmSimulation.allCases)
                    imported.removeAll { $0 == lut }
                    steps.append("remove \(lut)")
                case 3:
                    // Adjust, switch to a built-in look, or switch to a LUT (imported or not yet).
                    var recipe = book.selected.recipe
                    recipe.highlight = Double.random(in: -2...4, using: &rng)
                    switch Int.random(in: 0..<3, using: &rng) {
                    case 0: break
                    case 1: recipe.importedLUT = nil
                    default: recipe.importedLUT = lut
                    }
                    book.updateSelected(recipe)
                    steps.append("update \(recipe.importedLUT ?? "built-in")")
                case 4:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    let name = names.randomElement(using: &rng)!
                    book.rename(id, to: name)
                    steps.append("rename \(name)")
                case 5:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    book.duplicate(id)
                    steps.append("duplicate")
                case 6:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    let hide = Bool.random(using: &rng)
                    book.setHidden(id, hide)
                    steps.append("hide \(hide)")
                case 7 where !book.visible.isEmpty:
                    let src = Int.random(in: 0..<book.visible.count, using: &rng)
                    let dst = Int.random(in: 0...book.visible.count, using: &rng)
                    book.moveVisible(fromOffsets: IndexSet(integer: src), toOffset: dst)
                    steps.append("move \(src)->\(dst)")
                default:
                    book.select(book.recipes.randomElement(using: &rng)!.id)
                    steps.append("select")
                }
            }
            book.addMissingImportedLUTs(imported.map { (name: $0, displayName: $0) })
            for lut in imported {
                XCTAssertTrue(
                    book.recipes.contains { $0.recipe.importedLUT == lut }, "case \(seed): \(lut) after \(steps)")
            }
        }
    }

    /// INV-BOOK-3: in either build (Debug ships every built-in look, the App Store build the standard look and Portra,
    /// ADR 0010), whatever the user did to the saved recipes, after launch no recipe falls back to
    /// a look the build doesn't ship, not even one on an imported LUT, some recipe is visible and
    /// selected, and the adjustments of every recipe the user changed are kept.
    func testNoRecipeRendersAMissingLook() {
        var rng = SplitMix64(seed: 8)
        let luts = ["Kodak", "FLog2_to_PROVIA"]
        let builds: [[FilmSimulation]] = [FilmSimulation.allCases, [.standard, .portra400vc]]
        let names = ["", "別名", " お気に入り "]
        for seed in 0..<cases {
            let available = builds.randomElement(using: &rng)!
            var book = RecipeBook.initial(migrating: Bool.random(using: &rng) ? randomRecipe(&rng) : nil)
            var steps: [String] = ["available \(available)"]
            for _ in 0..<Int.random(in: 0...12, using: &rng) {
                let lut = luts.randomElement(using: &rng)!
                switch Int.random(in: 0..<9, using: &rng) {
                case 0:
                    book.addImportedLUT(named: lut, displayName: lut)
                    steps.append("add \(lut)")
                case 1:
                    book.removeImportedLUT(named: lut, available: available)
                    steps.append("remove \(lut)")
                case 2:
                    book.updateSelected(randomRecipe(&rng))
                    steps.append("update")
                case 3:
                    book.moveOffMissingLooks(available: available)
                    steps.append("launch")
                case 4:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    let name = names.randomElement(using: &rng)!
                    book.rename(id, to: name)
                    steps.append("rename \(name)")
                case 5:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    book.duplicate(id)
                    steps.append("duplicate")
                case 6:
                    let id = book.recipes.randomElement(using: &rng)!.id
                    let hide = Bool.random(using: &rng)
                    book.setHidden(id, hide)
                    steps.append("hide \(hide)")
                case 7 where !book.visible.isEmpty:
                    let src = Int.random(in: 0..<book.visible.count, using: &rng)
                    let dst = Int.random(in: 0...book.visible.count, using: &rng)
                    book.moveVisible(fromOffsets: IndexSet(integer: src), toOffset: dst)
                    steps.append("move \(src)->\(dst)")
                default:
                    book.select(book.recipes.randomElement(using: &rng)!.id)
                    steps.append("select")
                }
            }
            var adjustments: [UUID: Recipe] = [:]
            for saved in book.recipes { adjustments[saved.id] = ignoringLook(saved.recipe) }
            let changed = book.recipes.filter { ignoringLook($0.recipe) != Recipe() }.map(\.id)
            book.moveOffMissingLooks(available: available)
            for id in changed {
                XCTAssertTrue(
                    book.recipes.contains { $0.id == id }, "case \(seed): a changed recipe went after \(steps)")
            }
            for saved in book.recipes {
                XCTAssertTrue(
                    available.contains(saved.recipe.filmSimulation), "case \(seed): \(saved.name) after \(steps)")
            }
            for saved in book.recipes {
                XCTAssertEqual(
                    ignoringLook(saved.recipe), adjustments[saved.id], "case \(seed): \(saved.name) after \(steps)")
            }
            XCTAssertTrue(book.recipes.contains { $0.id == book.selectedID }, "case \(seed): \(steps)")
            XCTAssertFalse(book.visible.isEmpty, "case \(seed): \(steps)")
        }
    }

    /// INV-BOOK-5: in either build, whatever the user did to the saved recipes (switch looks or
    /// LUTs, duplicate, hide), after launch every built-in look the build ships is rendered by some
    /// recipe that is not on an imported LUT (#91), so a look added in an update can be chosen.
    func testEveryShippedLookHasARecipeAfterLaunch() {
        var rng = SplitMix64(seed: 10)
        let builds: [[FilmSimulation]] = [FilmSimulation.allCases, [.standard, .portra400vc]]
        for seed in 0..<cases {
            let available = builds.randomElement(using: &rng)!
            // A book saved by an older build lacks the looks added since.
            let older = Array(FilmSimulation.allCases.dropFirst(Int.random(in: 0...1, using: &rng)))
            var book = RecipeBook.initial(available: older)
            var steps: [String] = ["available \(available)", "older \(older)"]
            for _ in 0..<Int.random(in: 0...12, using: &rng) {
                switch Int.random(in: 0..<5, using: &rng) {
                case 0:
                    var recipe = book.selected.recipe
                    recipe.filmSimulation = FilmSimulation.allCases.randomElement(using: &rng)!
                    recipe.importedLUT = Bool.random(using: &rng) ? "Kodak" : nil
                    book.updateSelected(recipe)
                    steps.append("update \(recipe.filmSimulation) \(recipe.importedLUT ?? "")")
                case 1:
                    book.duplicate(book.recipes.randomElement(using: &rng)!.id)
                    steps.append("duplicate")
                case 2:
                    let hide = Bool.random(using: &rng)
                    book.setHidden(book.recipes.randomElement(using: &rng)!.id, hide)
                    steps.append("hide \(hide)")
                case 3:
                    book.moveOffMissingLooks(available: available)
                    book.addMissingBuiltInLooks(available: available)
                    steps.append("launch")
                default:
                    book.select(book.recipes.randomElement(using: &rng)!.id)
                    steps.append("select")
                }
            }
            book.moveOffMissingLooks(available: available)
            book.addMissingBuiltInLooks(available: available)
            for look in available {
                XCTAssertTrue(
                    book.recipes.contains { $0.recipe.importedLUT == nil && $0.recipe.filmSimulation == look },
                    "case \(seed): \(look) after \(steps)")
            }
            for saved in book.recipes {
                XCTAssertTrue(
                    available.contains(saved.recipe.filmSimulation), "case \(seed): \(saved.name) after \(steps)")
            }
        }
    }

    /// INV-BOOK-4: at every step of any edit sequence, the book has at least one visible recipe,
    /// `selectedID` points to a visible recipe, every recipe has a non-blank name, and reordering
    /// visible recipes never drops, duplicates or unhides/hides any recipe.
    func testVisibleAndSelectedInvariantsAlwaysHold() {
        var rng = SplitMix64(seed: 9)
        let luts = ["Kodak", "FLog2_to_PROVIA"]
        let builds: [[FilmSimulation]] = [FilmSimulation.allCases, [.standard, .portra400vc]]
        let names = ["", "   ", "\n", "夜", " お気に入り ", "Portra 400"]
        for seed in 0..<cases {
            let available = builds.randomElement(using: &rng)!
            var book = RecipeBook.initial(
                available: available, migrating: Bool.random(using: &rng) ? randomRecipe(&rng) : nil)
            var steps: [String] = ["available \(available)"]
            assertBookInvariants(book, context: "case \(seed) init: \(steps)")

            for _ in 0..<Int.random(in: 1...15, using: &rng) {
                let lut = luts.randomElement(using: &rng)!
                let targetID = book.recipes.randomElement(using: &rng)!.id
                switch Int.random(in: 0..<10, using: &rng) {
                case 0:
                    book.addImportedLUT(named: lut, displayName: lut)
                    steps.append("add \(lut)")
                case 1:
                    book.renameImportedLUT(named: lut, from: lut, to: "renamed \(lut)")
                    steps.append("renameLUT \(lut)")
                case 2:
                    book.removeImportedLUT(named: lut, available: available)
                    steps.append("remove \(lut)")
                case 3:
                    book.moveOffMissingLooks(available: available)
                    steps.append("launch")
                case 4:
                    book.updateSelected(randomRecipe(&rng))
                    steps.append("update")
                case 5:
                    let name = names.randomElement(using: &rng)!
                    book.rename(targetID, to: name)
                    steps.append("rename \(name)")
                case 6:
                    book.duplicate(targetID)
                    steps.append("duplicate")
                case 7:
                    let hide = Bool.random(using: &rng)
                    book.setHidden(targetID, hide)
                    steps.append("hide \(hide)")
                case 8 where !book.visible.isEmpty:
                    let beforeIDs = Set(book.recipes.map(\.id))
                    let beforeHidden = Set(book.hidden.map(\.id))
                    let src = Int.random(in: 0..<book.visible.count, using: &rng)
                    let dst = Int.random(in: 0...book.visible.count, using: &rng)
                    book.moveVisible(fromOffsets: IndexSet(integer: src), toOffset: dst)
                    steps.append("move \(src)->\(dst)")
                    XCTAssertEqual(Set(book.recipes.map(\.id)), beforeIDs, "case \(seed): \(steps)")
                    XCTAssertEqual(Set(book.hidden.map(\.id)), beforeHidden, "case \(seed): \(steps)")
                default:
                    book.select(targetID)
                    steps.append("select")
                }
                assertBookInvariants(book, context: "case \(seed): \(steps)")
            }
            let decoded = RecipeBook.decoded(from: book.encoded)
            assertBookInvariants(decoded, context: "case \(seed) decoded: \(steps)")
        }
    }

    private func assertBookInvariants(
        _ book: RecipeBook, context: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertFalse(book.recipes.isEmpty, context, file: file, line: line)
        XCTAssertFalse(book.visible.isEmpty, context, file: file, line: line)
        XCTAssertFalse(book.selected.isHidden, context, file: file, line: line)
        XCTAssertEqual(book.selectedID, book.selected.id, context, file: file, line: line)
        XCTAssertTrue(book.visible.contains { $0.id == book.selectedID }, context, file: file, line: line)
        for saved in book.recipes {
            XCTAssertFalse(
                saved.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "\(context) empty name on \(saved.id)",
                file: file, line: line
            )
        }
    }

    /// The recipe with its built-in look blanked out, to compare everything else.
    private func ignoringLook(_ recipe: Recipe) -> Recipe {
        var r = recipe
        r.filmSimulation = .provia
        return r
    }

    // MARK: - Grain

    /// INV-GRAIN-1: the grain weight is never negative, never above its peak 4/(3√3) at L = 1/3,
    /// and fades to 0 at black and white, so grain never shows in clipped shadows or highlights.
    func testGrainWeightStaysBetweenZeroAndItsPeak() {
        var rng = SplitMix64(seed: 6)
        let peak = 4 / (3 * 3.0.squareRoot())
        // Past 0 and 1 too: luma from a LUT can overshoot, and the weight must clamp it.
        for l in [-1, 0, 1, 2] + (0..<cases).map({ _ in Double.random(in: -0.5...1.5, using: &rng) }) {
            let w = Grain.weight(luminance: l)
            XCTAssertGreaterThanOrEqual(w, 0, "L=\(l)")
            XCTAssertLessThanOrEqual(w, peak + 1e-15, "L=\(l)")  // one ulp of the peak
            if l <= 0 || l >= 1 { XCTAssertEqual(w, 0, "L=\(l)") }
        }
    }
}

/// Small seeded generator (SplitMix64) so a failing case can be replayed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension SplitMix64 {
    /// Three independent values in `range`: an RGB triple or a point in a LUT's cube.
    mutating func triple(in range: ClosedRange<Double> = 0...1) -> SIMD3<Double> {
        SIMD3(
            Double.random(in: range, using: &self), Double.random(in: range, using: &self),
            Double.random(in: range, using: &self))
    }
}
