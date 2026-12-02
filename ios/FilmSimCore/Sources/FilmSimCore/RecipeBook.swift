import Foundation

/// A recipe the user keeps under a name (#54). The camera's recipe strip lists these.
public struct SavedRecipe: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var recipe: Recipe
    public var isHidden: Bool
    /// Set on the plain recipe made when a LUT is imported, to the LUT's name. It lets deleting and
    /// renaming the LUT act on that recipe only, not on another recipe switched to the same LUT.
    /// Cleared once the recipe switches to another look or the LUT is deleted.
    public var createdForLUT: String?

    public init(id: UUID = UUID(), name: String, recipe: Recipe, isHidden: Bool = false, createdForLUT: String? = nil) {
        self.id = id
        self.name = name
        self.recipe = recipe
        self.isHidden = isHidden
        self.createdForLUT = createdForLUT
    }
}

/// The saved recipes, in the order the strip shows them, and the one in use.
/// Stored as JSON under `storageKey`.
public struct RecipeBook: Codable, Equatable, Sendable {
    public static let storageKey = "recipeBook"

    public private(set) var recipes: [SavedRecipe]
    public private(set) var selectedID: UUID

    /// One plain recipe per built-in film simulation in `available` (the ones this build ships a
    /// LUT for), named like it. `migrating` is the recipe the app used before recipes were saved
    /// (`Recipe.storageKey`): it is selected, either as the matching plain recipe or, when it has
    /// adjustments or an imported LUT, as a recipe of its own.
    public static func initial(
        available: [FilmSimulation] = FilmSimulation.allCases, migrating last: Recipe? = nil
    ) -> RecipeBook {
        let looks = available.isEmpty ? FilmSimulation.allCases : available
        let recipes = looks.map { SavedRecipe(name: $0.displayName, recipe: Self.plain($0)) }
        var book = RecipeBook(recipes: recipes, selectedID: recipes[0].id)
        guard let last else { return book }
        if let plain = recipes.first(where: { $0.recipe == last }) {
            book.selectedID = plain.id
        } else {
            let kept = SavedRecipe(name: "以前の設定", recipe: last)
            book.recipes.append(kept)
            book.selectedID = kept.id
        }
        return book
    }

    /// The book stored in `data`, or a fresh one (migrating `last`) when nothing decodes.
    public static func decoded(from data: Data, migrating last: Recipe? = nil) -> RecipeBook {
        if var book = try? JSONDecoder().decode(RecipeBook.self, from: data), !book.recipes.isEmpty {
            book.ensureVisibleSelection()
            return book
        }
        return initial(migrating: last)
    }

    public var encoded: Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    /// The recipes the strip shows.
    public var visible: [SavedRecipe] { recipes.filter { !$0.isHidden } }

    /// Recipes hidden from the camera's strip.
    public var hidden: [SavedRecipe] { recipes.filter(\.isHidden) }

    /// The recipe in use. Falls back to the first visible one if the selection went missing.
    public var selected: SavedRecipe {
        recipes.first { $0.id == selectedID && !$0.isHidden } ?? visible.first ?? recipes[0]
    }

    public mutating func select(_ id: UUID) {
        guard recipes.contains(where: { $0.id == id && !$0.isHidden }) else { return }
        selectedID = id
    }

    /// Whether `id` can be hidden from the strip. At least one recipe stays visible.
    public func canHide(_ id: UUID) -> Bool {
        recipes.contains { $0.id == id && !$0.isHidden } && visible.count > 1
    }

    /// Renames a recipe. Blank names and unknown ids are ignored.
    public mutating func rename(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = recipes.firstIndex(where: { $0.id == id }) else { return }
        recipes[i].name = trimmed
    }

    /// Duplicates `id` right after it, gives the copy a unique name, selects it, and returns its id.
    /// The copy is the user's recipe (`createdForLUT` is nil), even when duplicating a LUT's recipe.
    @discardableResult
    public mutating func duplicate(_ id: UUID) -> UUID? {
        guard let i = recipes.firstIndex(where: { $0.id == id }) else { return nil }
        let source = recipes[i]
        let name = Self.uniqueCopyName(for: source.name, existing: Set(recipes.map(\.name)))
        let copy = SavedRecipe(name: name, recipe: source.recipe, isHidden: false, createdForLUT: nil)
        recipes.insert(copy, at: i + 1)
        selectedID = copy.id
        return copy.id
    }

    /// Shows or hides a recipe on the camera's strip. At least one recipe stays visible; hiding the
    /// last visible one is ignored. Hiding the selected recipe moves selection to the next visible
    /// recipe, or the previous one if it was last.
    public mutating func setHidden(_ id: UUID, _ hidden: Bool) {
        guard let i = recipes.firstIndex(where: { $0.id == id }), recipes[i].isHidden != hidden else { return }
        if hidden {
            guard canHide(id) else { return }
            recipes[i].isHidden = true
            if selectedID == id {
                if let next = recipes[(i + 1)...].first(where: { !$0.isHidden }) {
                    selectedID = next.id
                } else if let prev = recipes[..<i].last(where: { !$0.isHidden }) {
                    selectedID = prev.id
                }
            }
        } else {
            recipes[i].isHidden = false
        }
    }

    /// Reorders the visible recipes (`book.visible` indices, as `List.onMove` gives).
    /// Hidden recipes stay at their positions in `recipes`.
    public mutating func moveVisible(fromOffsets source: IndexSet, toOffset destination: Int) {
        let visibleIndices = recipes.indices.filter { !recipes[$0].isHidden }
        let currentVisible = visibleIndices.map { recipes[$0] }
        guard let reordered = Self.moved(currentVisible, fromOffsets: source, toOffset: destination) else { return }
        for (slot, movedRecipe) in zip(visibleIndices, reordered) {
            recipes[slot] = movedRecipe
        }
    }

    /// Replaces the settings of the recipe in use, keeping its name. A recipe made for a LUT that
    /// switches to another look stops being that LUT's recipe for good (#88), so the LUT gets a
    /// plain recipe again at launch and renaming the LUT no longer renames this one.
    public mutating func updateSelected(_ recipe: Recipe) {
        guard let i = recipes.firstIndex(where: { $0.id == selected.id }) else { return }
        recipes[i].recipe = recipe
        if let lut = recipes[i].createdForLUT, recipe.importedLUT != lut {
            recipes[i].createdForLUT = nil
        }
    }

    /// A plain recipe for an imported LUT, unless one was already made for it or already uses it
    /// (even if hidden: hiding a LUT's recipes is the user's choice, so launch does not add it again).
    public mutating func addImportedLUT(named lutName: String, displayName: String) {
        guard !recipes.contains(where: { $0.createdForLUT == lutName || $0.recipe.importedLUT == lutName }) else {
            return
        }
        recipes.append(SavedRecipe(name: displayName, recipe: Self.plain(lutName), createdForLUT: lutName))
    }

    /// Adds recipes for LUTs that were imported before recipes were saved (or that have none for
    /// another reason), so every imported LUT can be chosen. Run at launch.
    public mutating func addMissingImportedLUTs(_ luts: [(name: String, displayName: String)]) {
        for lut in luts { addImportedLUT(named: lut.name, displayName: lut.displayName) }
    }

    /// Adds a plain recipe, at the end, for each built-in look in `available` that no recipe renders
    /// (one on an imported LUT does not count), so a look added in an update shows on the strip of
    /// a book saved before it. Like `addImportedLUT`, a hidden recipe counts, and a look the user
    /// switched every recipe away from comes back. Run at launch, after `moveOffMissingLooks`.
    public mutating func addMissingBuiltInLooks(available: [FilmSimulation]) {
        for look in available
        where !recipes.contains(where: { $0.recipe.importedLUT == nil && $0.recipe.filmSimulation == look }) {
            recipes.append(SavedRecipe(name: look.displayName, recipe: Self.plain(look)))
        }
    }

    /// The LUT's display name changed: the recipe made for it follows, unless the user has
    /// named that recipe something else.
    public mutating func renameImportedLUT(
        named lutName: String, from oldDisplayName: String, to newDisplayName: String
    ) {
        for i in recipes.indices where recipes[i].createdForLUT == lutName && recipes[i].name == oldDisplayName {
            recipes[i].name = newDisplayName
        }
    }

    /// After an imported LUT is deleted: the untouched recipe made for it goes. Every other recipe
    /// that used it stays and drops the LUT, rendering with its built-in look as before
    /// (`ResolvedLook`), so nothing the user set up is lost. That look is one of `available`, as
    /// `moveOffMissingLooks` keeps it.
    public mutating func removeImportedLUT(named lutName: String, available: [FilmSimulation]) {
        recipes.removeAll { $0.createdForLUT == lutName && Self.isPlain($0.recipe, lut: lutName) }
        for i in recipes.indices where recipes[i].recipe.importedLUT == lutName {
            recipes[i].recipe.importedLUT = nil
            recipes[i].createdForLUT = nil
        }
        moveOffMissingLooks(available: available)
    }

    /// Moves every recipe off the built-in looks this build doesn't ship. `available` are the ones
    /// it does, the first being where moved recipes go. The App Store build has no Fujifilm LUTs
    /// (ADR 0010): the untouched plain recipe of a missing look goes, and any other recipe on a
    /// missing look moves, keeping its adjustments. A recipe on an imported LUT moves too, since
    /// it renders its built-in look whenever the LUT can't be read. Does nothing when every look,
    /// or none, is available. Run at launch; deleting a LUT runs it as well.
    public mutating func moveOffMissingLooks(available: [FilmSimulation]) {
        let missing = Set(FilmSimulation.allCases).subtracting(available)
        if let destination = available.first, !missing.isEmpty {
            recipes.removeAll { saved in
                let sim = saved.recipe.filmSimulation
                return missing.contains(sim) && saved.createdForLUT == nil && saved.name == sim.displayName
                    && saved.recipe == Self.plain(sim)
            }
            for i in recipes.indices where missing.contains(recipes[i].recipe.filmSimulation) {
                recipes[i].recipe.filmSimulation = destination
            }
        }
        if recipes.isEmpty { self = .initial(available: available) }
        ensureVisibleSelection()
    }

    private mutating func ensureVisibleSelection() {
        if visible.isEmpty, !recipes.isEmpty {
            recipes[0].isHidden = false
        }
        if !visible.contains(where: { $0.id == selectedID }), let first = visible.first {
            selectedID = first.id
        }
    }

    private static func uniqueCopyName(for name: String, existing: Set<String>) -> String {
        let copyTag = " コピー"
        var base = name
        if base.hasSuffix(copyTag) {
            let prefix = String(base.dropLast(copyTag.count))
            if !prefix.isEmpty { base = prefix }
        } else if let range = base.range(of: copyTag, options: .backwards) {
            let tail = base[range.upperBound...]
            if tail.count >= 2, tail.first == " ",
                tail.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber })
            {
                let prefix = String(base[..<range.lowerBound])
                if !prefix.isEmpty { base = prefix }
            }
        }
        let first = "\(base)\(copyTag)"
        if !existing.contains(first) { return first }
        var n = 2
        while existing.contains("\(first) \(n)") { n += 1 }
        return "\(first) \(n)"
    }

    private static func moved<T>(_ array: [T], fromOffsets source: IndexSet, toOffset destination: Int) -> [T]? {
        guard (0...array.count).contains(destination),
            source.allSatisfy({ (0..<array.count).contains($0) })
        else { return nil }
        if source.isEmpty { return array }
        let moving = source.sorted().map { array[$0] }
        let removedBefore = source.filter { $0 < destination }.count
        var result: [T] = []
        result.reserveCapacity(array.count)
        for (index, element) in array.enumerated() where !source.contains(index) {
            result.append(element)
        }
        result.insert(contentsOf: moving, at: destination - removedBefore)
        return result
    }

    private static func plain(_ simulation: FilmSimulation) -> Recipe {
        var recipe = Recipe()
        recipe.filmSimulation = simulation
        return recipe
    }

    private static func plain(_ lutName: String) -> Recipe {
        var recipe = Recipe()
        recipe.importedLUT = lutName
        return recipe
    }

    /// Whether `recipe` is the plain recipe for the LUT, whatever built-in look it falls back to
    /// (`moveOffMissingLooks` may have moved that look).
    private static func isPlain(_ recipe: Recipe, lut lutName: String) -> Bool {
        var r = recipe
        r.filmSimulation = Recipe().filmSimulation
        return r == plain(lutName)
    }
}
