import FilmSimCore
import PhotosUI
import SwiftUI

/// Pick a DNG from the library, re-develop with a recipe, save.
struct DevelopView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picked: PhotosPickerItem?
    @State private var rawData: Data?

    /// Only when opened without a DNG (from Settings) is there a button to pick one.
    private let picksRaw: Bool
    /// The shot being re-developed, when opened from the review screen. Saves then join the shot
    /// log as new shots of the same RAW, so they show in the review screen next to the original.
    private let source: ShotRecord?
    /// This develop's exposure compensation in EV. Starts at the source shot's, so the first develop
    /// matches the photo (#65); it is a gain, so any value on the camera's ±3 dial develops the same
    /// as if the shot had been taken with it. 0 for a DNG picked from Settings.
    @State private var exposureCompensation: Double
    /// The source shot's match to the preview's brightness (`BrightnessMatch`), kept as it was:
    /// there is no preview frame to measure again. 0 for a DNG picked from Settings.
    private var brightnessMatch: Double { source?.brightnessMatch ?? 0 }

    /// `rawData` opens with that DNG already loaded, for re-developing `source` from the review screen.
    init(rawData: Data? = nil, source: ShotRecord? = nil) {
        _rawData = State(initialValue: rawData)
        picksRaw = rawData == nil
        self.source = source
        _exposureCompensation = State(initialValue: source?.exposureCompensation ?? 0)
    }
    @State private var preview: UIImage?
    /// The selected saved recipe; the sliders edit it, and the camera develops new shots with it.
    @ObservedObject private var recipes = RecipeStore.shared
    /// Shared with the camera and settings screens. The DNG holds the whole sensor, so any choice works.
    @AppStorage(FocalLength.storageKey) private var focalLength = FocalLength.default
    @State private var message: String?
    /// One preview develop runs at a time. A newer recipe only replaces the single waiting request.
    @State private var renderGeneration = 0
    @State private var renderTask: Task<Void, Never>?
    @State private var isSaving = false

    private var recipe: Binding<Recipe> { recipes.current }

    /// The slider's value snapped to the dial's 1/3 grid, so float steps do not drift.
    private var thirdsOfAStop: Binding<Double> {
        Binding(
            get: { exposureCompensation },
            set: {
                exposureCompensation = Double(ExposureCompensation.ev(thirds: ExposureCompensation.thirds(Float($0))))
            }
        )
    }

    var body: some View {
        NavigationStack {
            VStack {
                if let preview {
                    Image(uiImage: preview).resizable().scaledToFit()
                } else if picksRaw {
                    ContentUnavailableView(
                        "RAW を選ぶ", systemImage: "photo", description: Text("左上の「RAW を選ぶ」から、写真ライブラリの DNG を選ぶ"))
                } else if message == nil {
                    // Opened with the RAW already loaded; the first develop is on its way.
                    ProgressView("現像しています…").frame(maxHeight: .infinity)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Form {
                    Section {
                        LookPicker(title: "ルック", recipe: recipe)
                        Picker("画角", selection: $focalLength) {
                            ForEach(FocalLength.allCases, id: \.self) { Text($0.displayName) }
                        }
                        LabeledContent("露出補正 \(ExposureCompensation.label(Float(exposureCompensation)))") {
                            Slider(
                                value: thirdsOfAStop,
                                in: Double(-ExposureCompensation.limitEV)...Double(ExposureCompensation.limitEV),
                                step: 1.0 / Double(ExposureCompensation.stepsPerEV))
                        }
                        RecipeAdjustmentRows(recipe: recipe)
                    } footer: {
                        Text(
                            "「写真を保存」で、この設定で現像した写真を写真ライブラリに新しく足す。元の写真と RAW はそのまま残る。露出補正はこの写真だけのもので、初めは撮ったときの値。ほかの調整は、選んでいるレシピに入り、カメラの撮影にも効く。"
                        )
                    }
                }
            }
            .navigationTitle("現像し直す")
            .toolbar {
                // Opened full screen from the review screen, where swiping down does not close it.
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                if picksRaw {
                    ToolbarItem(placement: .topBarLeading) {
                        PhotosPicker(
                            "RAW を選ぶ",
                            selection: $picked,
                            matching: .images,
                            photoLibrary: .shared()
                        )
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("写真を保存") { Task { await save() } }.disabled(rawData == nil || isSaving)
                }
            }
            .onChange(of: picked) { _, item in Task { await load(item) } }
            .onAppear { scheduleRender() }
            .onDisappear {
                renderTask?.cancel()
                renderTask = nil
            }
            .onChange(of: recipes.selected.recipe) { _, _ in scheduleRender() }
            .onChange(of: focalLength) { _, _ in scheduleRender() }
            .onChange(of: exposureCompensation) { _, _ in scheduleRender() }
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            rawData = try await LibraryRaw.load(from: item)
            message = nil
            scheduleRender()
        } catch {
            rawData = nil
            preview = nil
            renderGeneration += 1
            message = error.localizedDescription
        }
    }

    /// Starts a preview develop, or remembers that the latest recipe still needs one.
    /// The in-flight develop runs to completion; its image is shown only if no newer request arrived.
    /// `drainRenders` keeps going while `renderGeneration` advanced during the await, so an
    /// `onChange` that fires mid-render does not race the published preview.
    private func scheduleRender() {
        guard rawData != nil else { return }
        renderGeneration += 1
        guard renderTask == nil else { return }
        renderTask = Task { await drainRenders() }
    }

    private func drainRenders() async {
        defer { renderTask = nil }
        while !Task.isCancelled {
            guard let rawData else { return }
            let current = recipe.wrappedValue
            let currentFocal = focalLength
            let currentCompensation = exposureCompensation
            let epoch = renderGeneration
            let rendered = await Developer.shared.displayCGImage(
                rawData: rawData, scaleFactor: 0.25, recipe: current, exposureCompensation: currentCompensation,
                brightnessMatch: brightnessMatch, focalLength: currentFocal
            )
            if Task.isCancelled { return }
            if renderGeneration != epoch || recipe.wrappedValue != current || focalLength != currentFocal
                || exposureCompensation != currentCompensation
            {
                guard self.rawData != nil else { return }
                continue
            }
            if let cg = rendered.image {
                preview = UIImage(cgImage: cg)
                message = nil
            } else {
                preview = nil
                message = rendered.reason ?? "RAW として現像できません"
            }
            return
        }
    }

    private func save() async {
        guard let rawData, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let recipe = recipes.selected
        let focal = focalLength
        let result = await Developer.shared.developAndSave(
            rawData: rawData, saveDNG: false, recipe: recipe.recipe, exposureCompensation: exposureCompensation,
            brightnessMatch: brightnessMatch, focalLength: focal
        )
        if let source, let heic = result.heicAssetID {
            ShotStore.shared.append(
                ShotRecord(
                    date: Date(), heicAssetID: heic, dngAssetID: source.dngAssetID,
                    recipeName: recipe.name, recipe: recipe.recipe, focalLength: focal,
                    exposureCompensation: exposureCompensation, brightnessMatch: brightnessMatch
                ), thumbnailJPEG: result.thumbnailJPEG)
        }
        message = result.message
    }
}
