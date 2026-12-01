import FilmSimCore
import SwiftUI

/// Half-sheet opened by long-pressing a recipe on the camera's strip (#58).
/// Keeps the live preview visible above at `.medium` detent so slider edits show at once.
struct RecipeEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var recipes = RecipeStore.shared
    @State private var isRenaming = false
    @State private var newName = ""

    private var selected: SavedRecipe { recipes.selected }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LookPicker(title: "ルック", recipe: recipes.current)
                    RecipeAdjustmentRows(recipe: recipes.current)
                }
                Section {
                    Button("名前を変える") {
                        newName = selected.name
                        isRenaming = true
                    }
                    Button("複製") {
                        recipes.duplicate(selected.id)
                    }
                    NavigationLink("並べ替え・隠したレシピ") {
                        RecipeOrderView()
                    }
                    Button("帯から隠す", role: .destructive) {
                        recipes.setHidden(selected.id, true)
                        dismiss()
                    }
                    .disabled(!recipes.book.canHide(selected.id))
                } header: {
                    Text("レシピ")
                } footer: {
                    Text("隠したレシピは「並べ替え・隠したレシピ」から戻せます。少なくとも 1 つは帯に残ります。")
                }
            }
            .navigationTitle(selected.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .alert("名前を変える", isPresented: $isRenaming) {
                TextField("名前", text: $newName)
                Button("保存") { recipes.rename(selected.id, to: newName) }
                Button("キャンセル", role: .cancel) {}
            }
        }
    }
}

/// Reorders visible recipes on the strip and brings back hidden ones (#58).
struct RecipeOrderView: View {
    @ObservedObject private var recipes = RecipeStore.shared

    var body: some View {
        List {
            Section("帯に出すレシピ") {
                ForEach(recipes.book.visible) { saved in
                    HStack {
                        Text(saved.name)
                        if saved.id == recipes.selected.id {
                            Text("使用中")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            recipes.setHidden(saved.id, true)
                        } label: {
                            Image(systemName: "eye.slash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(!recipes.book.canHide(saved.id))
                        .accessibilityLabel("帯から隠す")
                    }
                    .deleteDisabled(true)
                    // Distinct per-section identity: otherwise a row brought back from the hidden
                    // section reuses its cell and never gets the reorder handle.
                    .id("visible-\(saved.id)")
                }
                .onMove { source, destination in
                    recipes.moveVisible(fromOffsets: source, toOffset: destination)
                }
            }
            if !recipes.book.hidden.isEmpty {
                Section("隠したレシピ") {
                    ForEach(recipes.book.hidden) { saved in
                        HStack {
                            Text(saved.name)
                            Spacer()
                            Button("戻す") {
                                recipes.setHidden(saved.id, false)
                            }
                            .buttonStyle(.borderless)
                        }
                        .deleteDisabled(true)
                        .id("hidden-\(saved.id)")
                    }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("レシピの並びと表示")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Shared recipe adjustments for the edit sheet and the develop screen.
struct RecipeAdjustmentRows: View {
    @Binding var recipe: Recipe

    var body: some View {
        slider("明るさ", value: $recipe.exposureEV, range: -2...2, step: 0.25, format: "%+.2f")
        slider("WB R", value: $recipe.wbShiftR, range: -9...9, step: 1, format: "%+.0f")
        slider("WB B", value: $recipe.wbShiftB, range: -9...9, step: 1, format: "%+.0f")
        slider("ハイライト", value: $recipe.highlight, range: -2...4, step: 1, format: "%+.0f")
        slider("シャドウ", value: $recipe.shadow, range: -2...4, step: 1, format: "%+.0f")
        Picker("グレイン", selection: $recipe.grainStrength) {
            ForEach(GrainStrength.allCases, id: \.self) { Text($0.label) }
        }
        Picker("グレインの大きさ", selection: $recipe.grainSize) {
            ForEach(GrainSize.allCases, id: \.self) { Text($0.label) }
        }
    }

    private func slider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        format: String
    ) -> some View {
        LabeledContent("\(title) \(String(format: format, value.wrappedValue))") {
            Slider(value: value, in: range, step: step)
        }
    }
}

extension GrainStrength {
    var label: String {
        switch self {
        case .off: return "なし"
        case .weak: return "弱"
        case .strong: return "強"
        }
    }
}

extension GrainSize {
    var label: String {
        switch self {
        case .small: return "小"
        case .large: return "大"
        }
    }
}
