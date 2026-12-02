import XCTest

@testable import FilmSimCore

final class RecipeBookTests: XCTestCase {
    /// The three looks the strip had before the standard one (#91). Tests that count positions
    /// on the strip start from these, so adding a look does not shift them.
    private let threeLooks: [FilmSimulation] = [.provia, .classicChrome, .portra400vc]

    func testInitialHasOnePlainRecipePerFilmSimulation() {
        let book = RecipeBook.initial()
        XCTAssertEqual(book.recipes.map(\.name), FilmSimulation.allCases.map(\.displayName))
        XCTAssertEqual(book.recipes.map(\.recipe.filmSimulation), FilmSimulation.allCases)
        for saved in book.recipes {
            var plain = Recipe()
            plain.filmSimulation = saved.recipe.filmSimulation
            XCTAssertEqual(saved.recipe, plain)
        }
        XCTAssertEqual(book.selected.id, book.recipes[0].id)
    }

    /// A plain last-used recipe selects the matching built-in one; nothing is added.
    func testMigratingAPlainRecipeSelectsItsSimulation() {
        var last = Recipe()
        last.filmSimulation = .classicChrome
        let book = RecipeBook.initial(migrating: last)
        XCTAssertEqual(book.recipes.count, FilmSimulation.allCases.count)
        XCTAssertEqual(book.selected.recipe, last)
    }

    /// Adjustments the user had made are kept as their own recipe and selected.
    func testMigratingAnAdjustedRecipeKeepsIt() {
        var last = Recipe()
        last.filmSimulation = .classicChrome
        last.grainStrength = .weak
        last.shadow = 1
        let book = RecipeBook.initial(migrating: last)
        XCTAssertEqual(book.recipes.count, FilmSimulation.allCases.count + 1)
        XCTAssertEqual(book.selected.recipe, last)
        XCTAssertEqual(book.selected.name, "以前の設定")
    }

    func testRoundTrip() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "FLog2_to_ETERNA", displayName: "Eterna")
        book.select(book.recipes.last!.id)
        XCTAssertEqual(RecipeBook.decoded(from: book.encoded), book)
    }

    func testBrokenDataStartsFreshAndMigrates() {
        var last = Recipe()
        last.filmSimulation = .portra400vc
        let book = RecipeBook.decoded(from: Data("not json".utf8), migrating: last)
        XCTAssertEqual(book.selected.recipe, last)
    }

    func testSelectIgnoresAnUnknownID() {
        var book = RecipeBook.initial()
        let before = book.selectedID
        book.select(UUID())
        XCTAssertEqual(book.selectedID, before)
    }

    func testUpdateSelectedKeepsTheName() {
        var book = RecipeBook.initial()
        book.select(book.recipes[1].id)
        var changed = book.selected.recipe
        changed.highlight = 2
        book.updateSelected(changed)
        XCTAssertEqual(book.recipes[1].recipe.highlight, 2)
        XCTAssertEqual(book.recipes[1].name, FilmSimulation.allCases[1].displayName)
        XCTAssertEqual(book.recipes[0].recipe.highlight, 0)
    }

    func testImportingALUTAddsOnePlainRecipe() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "コダック")
        book.addImportedLUT(named: "Kodak", displayName: "コダック")
        let added = book.recipes.filter { $0.recipe.importedLUT == "Kodak" }
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added.first?.name, "コダック")
    }

    func testDeletingALUTRemovesItsPlainRecipeAndMovesTheSelection() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "コダック")
        book.select(book.recipes.last!.id)
        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        XCTAssertFalse(book.recipes.contains { $0.recipe.importedLUT == "Kodak" })
        XCTAssertEqual(book.selected.id, book.recipes[0].id)
    }

    /// A recipe the user adjusted on top of the LUT stays, without the LUT; it renders with its
    /// built-in simulation as before.
    func testDeletingALUTKeepsAnAdjustedRecipe() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "コダック")
        book.select(book.recipes.last!.id)
        var adjusted = book.selected.recipe
        adjusted.grainStrength = .strong
        book.updateSelected(adjusted)
        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        XCTAssertEqual(book.selected.name, "コダック")
        XCTAssertEqual(book.selected.recipe.grainStrength, .strong)
        XCTAssertNil(book.selected.recipe.importedLUT)
    }

    /// The built-in "ナチュラル" (default Provia) switched to a LUT has the same settings as the
    /// LUT's own plain recipe; deleting the LUT must not take it away.
    func testDeletingALUTKeepsABuiltInRecipeSwitchedToIt() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "コダック")
        let natural = book.recipes[0]
        book.select(natural.id)
        var switched = natural.recipe
        switched.importedLUT = "Kodak"
        book.updateSelected(switched)

        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        XCTAssertEqual(book.recipes.count, FilmSimulation.allCases.count)
        XCTAssertTrue(book.recipes.contains { $0.id == natural.id })
        XCTAssertEqual(book.selected.id, natural.id)
        XCTAssertNil(book.selected.recipe.importedLUT)
        XCTAssertFalse(book.recipes.contains { $0.createdForLUT == "Kodak" })
    }

    /// LUTs imported before recipes were saved get a recipe at launch; ones that have one do not get another.
    func testMissingImportedLUTsAreAdded() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "コダック")
        book.addMissingImportedLUTs([("Kodak", "コダック"), ("Agfa", "アグファ")])
        XCTAssertEqual(book.recipes.filter { $0.createdForLUT == "Kodak" }.count, 1)
        XCTAssertEqual(book.recipes.last?.name, "アグファ")
        XCTAssertEqual(book.recipes.last?.recipe.importedLUT, "Agfa")
    }

    /// A LUT already used by another recipe (for example the migrated last-used one) gets no extra recipe.
    func testNoExtraRecipeForALUTAlreadyInUse() {
        var last = Recipe()
        last.importedLUT = "Kodak"
        var book = RecipeBook.initial(migrating: last)
        let count = book.recipes.count
        book.addMissingImportedLUTs([("Kodak", "コダック")])
        XCTAssertEqual(book.recipes.count, count)
    }

    func testRenamingALUTRenamesItsRecipeUnlessTheUserRenamedIt() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        book.renameImportedLUT(named: "Kodak", from: "Kodak", to: "コダック")
        XCTAssertEqual(book.recipes.last?.name, "コダック")
        book.renameImportedLUT(named: "Kodak", from: "別の名前", to: "ポートラ")
        XCTAssertEqual(book.recipes.last?.name, "コダック")
    }

    /// A recipe made for a LUT and switched to a built-in look is no longer the LUT's recipe (#88):
    /// the LUT gets a plain recipe again at launch.
    func testALUTGetsARecipeAgainAtLaunchAfterItsRecipeSwitchedLook() {
        var book = bookWithKodakRecipeSwitchedToBuiltIn()
        XCTAssertNil(book.selected.createdForLUT)
        book.addMissingImportedLUTs([("Kodak", "Kodak")])
        assertOneRecipeUses("Kodak", in: book)

        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        assertOneRecipeUses("Kodak", in: book)
    }

    /// Same, when the LUT is deleted and imported again before the next launch (#88).
    func testALUTGetsARecipeAgainWhenReimportedAfterItsRecipeSwitchedLook() {
        var book = bookWithKodakRecipeSwitchedToBuiltIn()
        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        assertOneRecipeUses("Kodak", in: book)
    }

    /// Once switched away, the recipe is the user's even when switched back with no adjustments:
    /// renaming the LUT does not rename it and deleting the LUT does not delete it.
    func testARecipeSwitchedBackToItsLUTIsNoLongerTheLUTsRecipe() {
        var book = bookWithKodakRecipeSwitchedToBuiltIn()
        book.renameImportedLUT(named: "Kodak", from: "Kodak", to: "コダック")
        XCTAssertEqual(book.selected.name, "Kodak")

        var back = Recipe()
        back.importedLUT = "Kodak"
        book.updateSelected(back)
        XCTAssertNil(book.selected.createdForLUT)
        book.renameImportedLUT(named: "Kodak", from: "Kodak", to: "コダック")
        XCTAssertEqual(book.selected.name, "Kodak")

        let id = book.selected.id
        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        XCTAssertTrue(book.recipes.contains { $0.id == id })
    }

    /// Adjusting the recipe made for a LUT, without changing the look, keeps it the LUT's recipe.
    func testAdjustingALUTRecipeKeepsItTheLUTsRecipe() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        book.select(book.recipes.last!.id)
        var adjusted = book.selected.recipe
        adjusted.highlight = 2
        book.updateSelected(adjusted)
        XCTAssertEqual(book.selected.createdForLUT, "Kodak")
        assertOneRecipeUses("Kodak", in: book)
        book.renameImportedLUT(named: "Kodak", from: "Kodak", to: "コダック")
        XCTAssertEqual(book.selected.name, "コダック")
    }

    /// A book with the plain recipe made for the "Kodak" LUT selected and switched to Classic Chrome.
    private func bookWithKodakRecipeSwitchedToBuiltIn() -> RecipeBook {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        book.select(book.recipes.last!.id)
        var switched = book.selected.recipe
        switched.importedLUT = nil
        switched.filmSimulation = .classicChrome
        book.updateSelected(switched)
        return book
    }

    private func assertOneRecipeUses(
        _ lut: String, in book: RecipeBook, file: StaticString = #filePath, line: UInt = #line
    ) {
        let count = book.recipes.filter { $0.recipe.importedLUT == lut }.count
        XCTAssertEqual(count, 1, "recipes using \(lut)", file: file, line: line)
    }

    // MARK: - A build without some built-in LUTs (ADR 0010)

    func testInitialSeedsOnlyTheAvailableLooks() {
        let book = RecipeBook.initial(available: [.portra400vc])
        XCTAssertEqual(book.recipes.map(\.recipe.filmSimulation), [.portra400vc])
        XCTAssertEqual(book.selected.id, book.recipes[0].id)
    }

    /// A fresh book loses the plain recipes of the missing looks and selects the remaining one.
    func testMissingLooksLoseTheirPlainRecipes() {
        var book = RecipeBook.initial()
        book.moveOffMissingLooks(available: [.portra400vc])
        XCTAssertEqual(book.recipes.map(\.name), [FilmSimulation.portra400vc.displayName])
        XCTAssertEqual(book.selected.recipe.filmSimulation, .portra400vc)
    }

    /// A recipe the user adjusted on a missing look stays, with its adjustments, on the first available look.
    func testAnAdjustedRecipeOnAMissingLookMovesToAnAvailableOne() {
        var book = RecipeBook.initial()
        book.select(book.recipes[2].id)
        var adjusted = book.selected.recipe
        adjusted.grainStrength = .strong
        book.updateSelected(adjusted)
        book.moveOffMissingLooks(available: [.portra400vc])
        XCTAssertEqual(book.recipes.count, 2)
        XCTAssertEqual(book.selected.name, FilmSimulation.classicChrome.displayName)
        XCTAssertEqual(book.selected.recipe.filmSimulation, .portra400vc)
        XCTAssertEqual(book.selected.recipe.grainStrength, .strong)
    }

    /// A recipe on an imported LUT keeps it, and the look it renders when the LUT can't be read is an
    /// available one, so a lost LUT file never leaves it on a look the build doesn't ship.
    func testALUTRecipeKeepsItsLUTAndFallsBackToAnAvailableLook() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        book.moveOffMissingLooks(available: [.portra400vc])
        let lutRecipe = book.recipes.first { $0.recipe.importedLUT == "Kodak" }
        XCTAssertEqual(lutRecipe?.recipe.filmSimulation, .portra400vc)
        XCTAssertEqual(lutRecipe?.createdForLUT, "Kodak")
    }

    /// The plain recipe made for a LUT is still recognised as untouched after its fallback look
    /// moved, so deleting the LUT removes it.
    func testDeletingALUTRemovesItsPlainRecipeAfterItsFallbackMoved() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        book.moveOffMissingLooks(available: [.portra400vc])
        book.removeImportedLUT(named: "Kodak", available: [.portra400vc])
        XCTAssertEqual(book.recipes.map(\.name), [FilmSimulation.portra400vc.displayName])
    }

    /// A recipe on an imported LUT keeps it; once the LUT is deleted, it falls back to an available look.
    func testALUTRecipeFallsBackToAnAvailableLookAfterTheLUTIsDeleted() {
        var book = RecipeBook.initial()
        book.moveOffMissingLooks(available: [.portra400vc])
        book.addImportedLUT(named: "FLog2_to_PROVIA", displayName: "Provia")
        book.select(book.recipes.last!.id)
        var adjusted = book.selected.recipe
        adjusted.shadow = 1
        book.updateSelected(adjusted)
        book.moveOffMissingLooks(available: [.portra400vc])
        XCTAssertEqual(book.selected.recipe.importedLUT, "FLog2_to_PROVIA")

        book.removeImportedLUT(named: "FLog2_to_PROVIA", available: [.portra400vc])
        XCTAssertEqual(book.selected.recipe.filmSimulation, .portra400vc)
        XCTAssertEqual(book.selected.recipe.shadow, 1)
    }

    /// The App Store build ships the standard look and Portra (ADR 0010): recipes on Fujifilm's
    /// looks move to the standard one, the first it ships.
    func testTheAppStoreBuildMovesRecipesToTheStandardLook() {
        var book = RecipeBook.initial()
        let proviaID = book.recipes.first { $0.recipe.filmSimulation == .provia }!.id
        book.select(proviaID)
        var adjusted = book.selected.recipe
        adjusted.highlight = 1
        book.updateSelected(adjusted)
        book.moveOffMissingLooks(available: [.standard, .portra400vc])
        XCTAssertEqual(book.recipes.map(\.recipe.filmSimulation), [.standard, .standard, .portra400vc])
        XCTAssertEqual(book.selected.id, proviaID)
        XCTAssertEqual(book.selected.recipe.highlight, 1)
    }

    // MARK: - A look added in an update (#91)

    /// A book saved before the standard look existed gets its plain recipe, at the end.
    func testALookAddedInAnUpdateGetsARecipeAtLaunch() {
        var book = RecipeBook.initial(available: threeLooks)
        let selected = book.selected.id
        book.addMissingBuiltInLooks(available: FilmSimulation.allCases)
        XCTAssertEqual(book.recipes.map(\.name), ["ナチュラル", "ネガフィルム", "アメリカ", "スタンダード"])
        XCTAssertEqual(book.recipes.last?.recipe, plain(.standard))
        XCTAssertEqual(book.selected.id, selected)
        let before = book
        book.addMissingBuiltInLooks(available: FilmSimulation.allCases)
        XCTAssertEqual(book, before)
    }

    /// A hidden recipe counts, like a hidden LUT recipe; one on an imported LUT does not.
    func testAHiddenRecipeCountsAndALUTRecipeDoesNot() {
        var book = RecipeBook.initial(available: [.standard, .portra400vc])
        book.setHidden(book.recipes[0].id, true)
        book.addMissingBuiltInLooks(available: [.standard, .portra400vc])
        XCTAssertEqual(book.recipes.count, 2)

        var onLUT = RecipeBook.initial(available: [.portra400vc])
        onLUT.addImportedLUT(named: "Kodak", displayName: "Kodak")
        onLUT.select(onLUT.recipes.last!.id)
        var recipe = onLUT.selected.recipe
        recipe.filmSimulation = .standard  // what it renders if the LUT can't be read
        onLUT.updateSelected(recipe)
        onLUT.addMissingBuiltInLooks(available: [.standard, .portra400vc])
        XCTAssertTrue(onLUT.recipes.contains { $0.recipe == plain(.standard) })
    }

    private func plain(_ look: FilmSimulation) -> Recipe {
        var recipe = Recipe()
        recipe.filmSimulation = look
        return recipe
    }

    func testEveryLookAvailableChangesNothing() {
        var book = RecipeBook.initial()
        let before = book
        book.moveOffMissingLooks(available: FilmSimulation.allCases)
        XCTAssertEqual(book, before)
        book.moveOffMissingLooks(available: [])
        XCTAssertEqual(book, before)
    }

    /// Books saved before `createdForLUT` existed still decode.
    func testDecodesABookWithoutCreatedForLUT() {
        let id = UUID()
        let json =
            #"{"recipes":[{"id":"\#(id)","name":"x","isHidden":false,"recipe":{"filmSimulation":"provia","exposureEV":0,"wbShiftR":0,"wbShiftB":0,"highlight":0,"shadow":0,"grainStrength":"off","grainSize":"small"}}],"selectedID":"\#(id)"}"#
        let book = RecipeBook.decoded(from: Data(json.utf8))
        XCTAssertEqual(book.recipes.count, 1)
        XCTAssertNil(book.recipes[0].createdForLUT)
    }

    // MARK: - Editing: rename, duplicate, hide, reorder (#58)

    func testRenameTrimsWhitespaceAndIgnoresBlankOrUnknown() {
        var book = RecipeBook.initial()
        let firstID = book.recipes[0].id
        book.rename(firstID, to: "  散歩用\n ")
        XCTAssertEqual(book.recipes[0].name, "散歩用")

        book.rename(firstID, to: "   \t\n")
        XCTAssertEqual(book.recipes[0].name, "散歩用")

        let before = book
        book.rename(UUID(), to: "別名")
        XCTAssertEqual(book, before)
    }

    func testUserRenamedLUTRecipeStopsFollowingLUTRenames() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        let lutID = book.recipes.last!.id
        book.rename(lutID, to: "マイコダック")
        book.renameImportedLUT(named: "Kodak", from: "Kodak", to: "コダック")
        XCTAssertEqual(book.recipes.last?.name, "マイコダック")
    }

    func testRenamedBuiltInRecipeSurvivesMoveOffMissingLooks() {
        var book = RecipeBook.initial()
        let proviaID = book.recipes[0].id
        book.rename(proviaID, to: "お気に入り")
        book.moveOffMissingLooks(available: [.portra400vc])
        let kept = book.recipes.first { $0.id == proviaID }
        XCTAssertEqual(kept?.name, "お気に入り")
        XCTAssertEqual(kept?.recipe.filmSimulation, .portra400vc)
    }

    func testDuplicateInsertsAfterSourceSelectsCopyAndMakesUniqueNames() {
        var book = RecipeBook.initial(available: threeLooks)
        let sourceID = book.recipes[0].id
        let copy1 = book.duplicate(sourceID)
        XCTAssertNotNil(copy1)
        XCTAssertEqual(book.recipes.map(\.name), ["ナチュラル", "ナチュラル コピー", "ネガフィルム", "アメリカ"])
        XCTAssertEqual(book.selectedID, copy1)

        // Duplicating the source again increments the copy number.
        let copy2 = book.duplicate(sourceID)
        XCTAssertNotNil(copy2)
        XCTAssertEqual(book.recipes[1].id, copy2)
        XCTAssertEqual(book.recipes[1].name, "ナチュラル コピー 2")

        // Duplicating a copy strips only the copy suffix, not unrelated numbers.
        let copy3 = book.duplicate(copy2!)
        XCTAssertNotNil(copy3)
        XCTAssertEqual(book.recipes[2].id, copy3)
        XCTAssertEqual(book.recipes[2].name, "ナチュラル コピー 3")

        book.rename(sourceID, to: "Portra 400")
        let portraCopy = book.duplicate(sourceID)
        XCTAssertEqual(book.recipes.first { $0.id == portraCopy }?.name, "Portra 400 コピー")

        XCTAssertNil(book.duplicate(UUID()))
    }

    func testDuplicatingALUTRecipeCreatesIndependentUserRecipe() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        let lutID = book.recipes.last!.id
        book.setHidden(lutID, true)

        let copyID = book.duplicate(lutID)!
        let copy = book.recipes.first { $0.id == copyID }!
        XCTAssertFalse(copy.isHidden)
        XCTAssertNil(copy.createdForLUT)
        XCTAssertEqual(copy.recipe.importedLUT, "Kodak")

        book.removeImportedLUT(named: "Kodak", available: FilmSimulation.allCases)
        XCTAssertFalse(book.recipes.contains { $0.id == lutID })
        let kept = book.recipes.first { $0.id == copyID }
        XCTAssertNotNil(kept)
        XCTAssertNil(kept?.recipe.importedLUT)
    }

    func testHideAndUnhideAndCannotHideLastVisibleRecipe() {
        var book = RecipeBook.initial(available: threeLooks)
        let ids = book.recipes.map(\.id)
        XCTAssertTrue(book.canHide(ids[0]))

        // Hiding the selected first recipe moves selection to the next visible one.
        book.setHidden(ids[0], true)
        XCTAssertEqual(book.selectedID, ids[1])
        XCTAssertEqual(book.visible.map(\.id), [ids[1], ids[2]])
        XCTAssertEqual(book.hidden.map(\.id), [ids[0]])

        // Hiding the last visible in strip order moves selection to the previous visible one.
        book.select(ids[2])
        book.setHidden(ids[2], true)
        XCTAssertEqual(book.selectedID, ids[1])
        XCTAssertEqual(book.visible.map(\.id), [ids[1]])

        // The last remaining visible recipe cannot be hidden.
        XCTAssertFalse(book.canHide(ids[1]))
        book.setHidden(ids[1], true)
        XCTAssertFalse(book.recipes[1].isHidden)

        // Selecting a hidden recipe is ignored; unhiding allows selecting it again.
        book.select(ids[0])
        XCTAssertEqual(book.selectedID, ids[1])
        book.setHidden(ids[0], false)
        book.select(ids[0])
        XCTAssertEqual(book.selectedID, ids[0])
    }

    func testHiddenLUTRecipeIsNotRecreatedAtLaunch() {
        var book = RecipeBook.initial()
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        let lutID = book.recipes.last!.id
        book.setHidden(lutID, true)
        book.addMissingImportedLUTs([("Kodak", "Kodak")])
        XCTAssertEqual(book.recipes.filter { $0.recipe.importedLUT == "Kodak" }.count, 1)
        XCTAssertTrue(book.recipes.first { $0.id == lutID }!.isHidden)
    }

    func testEnsureVisibleSelectionOnDecodeAndMissingLookRemoval() throws {
        let id1 = UUID()
        let id2 = UUID()
        let allHiddenJSON =
            #"{"recipes":[{"id":"\#(id1)","name":"a","isHidden":true,"recipe":{"filmSimulation":"provia","exposureEV":0,"wbShiftR":0,"wbShiftB":0,"highlight":0,"shadow":0,"grainStrength":"off","grainSize":"small"}},{"id":"\#(id2)","name":"b","isHidden":true,"recipe":{"filmSimulation":"portra400vc","exposureEV":0,"wbShiftR":0,"wbShiftB":0,"highlight":0,"shadow":0,"grainStrength":"off","grainSize":"small"}}],"selectedID":"\#(id2)"}"#
        let decoded = RecipeBook.decoded(from: Data(allHiddenJSON.utf8))
        XCTAssertFalse(decoded.visible.isEmpty)
        XCTAssertEqual(decoded.selectedID, id1)
        XCTAssertFalse(decoded.selected.isHidden)

        // When only plain missing-look recipes are visible and get removed, a remaining hidden
        // recipe becomes visible and selected.
        var book = RecipeBook.initial()
        book.setHidden(book.recipes[2].id, true)  // portra400vc hidden
        book.moveOffMissingLooks(available: [.portra400vc])
        XCTAssertEqual(book.recipes.count, 1)
        XCTAssertFalse(book.recipes[0].isHidden)
        XCTAssertEqual(book.selectedID, book.recipes[0].id)
    }

    func testMoveVisibleReordersStripAndKeepsHiddenInPlace() {
        var book = RecipeBook.initial(available: threeLooks)
        book.addImportedLUT(named: "Kodak", displayName: "Kodak")
        // [0: ナチュラル, 1: ネガフィルム(hidden), 2: アメリカ, 3: Kodak]
        let ids = book.recipes.map(\.id)
        book.setHidden(ids[1], true)

        // Move visible index 2 (Kodak) to start (destination 0).
        book.moveVisible(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(book.recipes.map(\.id), [ids[3], ids[1], ids[0], ids[2]])
        XCTAssertTrue(book.recipes[1].isHidden)

        // Move visible index 0 (Kodak) to end (destination 3).
        book.moveVisible(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(book.recipes.map(\.id), [ids[0], ids[1], ids[2], ids[3]])

        // Move visible index 0 (ナチュラル) to middle (destination 2 -> between アメリカ and Kodak).
        book.moveVisible(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertEqual(book.recipes.map(\.id), [ids[2], ids[1], ids[0], ids[3]])

        // Out-of-bounds moves are ignored.
        let before = book
        book.moveVisible(fromOffsets: IndexSet(integer: 5), toOffset: 0)
        book.moveVisible(fromOffsets: IndexSet(integer: 0), toOffset: 10)
        XCTAssertEqual(book, before)
    }
}

final class ShotLogTests: XCTestCase {
    func testRoundTripKeepsTheRecipeAsItWas() {
        var recipe = Recipe()
        recipe.filmSimulation = .classicChrome
        recipe.grainStrength = .weak
        let shot = ShotRecord(
            date: Date(timeIntervalSince1970: 1_790_000_000), heicAssetID: "A/L0/001", dngAssetID: "B/L0/001",
            recipeName: "散歩用", recipe: recipe, focalLength: .mm28
        )
        var log = ShotLog()
        log.append(shot)
        XCTAssertEqual(ShotLog.decoded(from: log.encoded), log)
    }

    func testRoundTripKeepsTheExposureCompensation() {
        var shot = ShotRecord(
            date: Date(timeIntervalSince1970: 1_790_000_000), heicAssetID: "A", dngAssetID: nil,
            recipeName: "x", recipe: Recipe(), focalLength: .mm35
        )
        XCTAssertEqual(shot.exposureCompensation, 0)
        XCTAssertEqual(shot.brightnessMatch, 0)
        shot.exposureCompensation = -2
        shot.brightnessMatch = 1.25
        var log = ShotLog()
        log.append(shot)
        let decoded = ShotLog.decoded(from: log.encoded).shots.first
        XCTAssertEqual(decoded?.exposureCompensation, -2)
        XCTAssertEqual(decoded?.brightnessMatch, 1.25)
    }

    /// Shots saved before #65 have no compensation: the camera applied it, so the DNG already has it.
    func testShotsFromBeforeTheCompensationFieldReadAsZero() throws {
        var log = ShotLog()
        log.append(
            ShotRecord(
                date: Date(timeIntervalSince1970: 0), heicAssetID: "A", dngAssetID: nil,
                recipeName: "x", recipe: Recipe(), focalLength: .mm35))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: log.encoded) as? [String: Any])
        var shots = try XCTUnwrap(json["shots"] as? [[String: Any]])
        shots[0]["exposureCompensation"] = nil
        shots[0]["brightnessMatch"] = nil
        json["shots"] = shots
        let old = try JSONSerialization.data(withJSONObject: json)
        let decoded = ShotLog.decoded(from: old)
        XCTAssertEqual(decoded.shots.count, 1)
        XCTAssertEqual(decoded.shots.first?.exposureCompensation, 0)
        XCTAssertEqual(decoded.shots.first?.brightnessMatch, 0)
    }

    func testNewestFirst() {
        var log = ShotLog()
        for i in 0..<3 {
            log.append(
                ShotRecord(
                    date: Date(timeIntervalSince1970: Double(i)), heicAssetID: "\(i)", dngAssetID: nil,
                    recipeName: "x", recipe: Recipe(), focalLength: .mm35
                ))
        }
        XCTAssertEqual(log.newestFirst.map(\.heicAssetID), ["2", "1", "0"])
    }

    func testRemove() {
        var log = ShotLog()
        let keep = ShotRecord(
            date: .now, heicAssetID: "a", dngAssetID: nil, recipeName: "x", recipe: Recipe(), focalLength: .mm35)
        let drop = ShotRecord(
            date: .now, heicAssetID: "b", dngAssetID: nil, recipeName: "x", recipe: Recipe(), focalLength: .mm35)
        log.append(keep)
        log.append(drop)
        log.remove(id: drop.id)
        XCTAssertEqual(log.shots, [keep])
    }

    func testMissingOrBrokenDataIsEmpty() {
        XCTAssertEqual(ShotLog.decoded(from: Data()), ShotLog())
        XCTAssertEqual(ShotLog.decoded(from: Data("{".utf8)), ShotLog())
    }
}
