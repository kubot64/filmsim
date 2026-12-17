import FilmSimCore
import SwiftUI

/// Opened from the camera's gear. Shooting settings (recipe, focal length, exposure compensation)
/// live on the camera screen only (ADR 0008); development tools show in Debug builds only (#59).
struct SettingsView: View {
    @AppStorage(AppPreferences.saveDNGKey) private var saveDNG = true
    @AppStorage(AppPreferences.showStatusKey) private var showStatus = false
    @AppStorage(AppPreferences.savePreviewFrameKey) private var savePreviewFrame = false
    @AppStorage(AppPreferences.saveIPhonePhotoKey) private var saveIPhonePhoto = false
    @AppStorage(AppPreferences.keepCapturesKey) private var keepCaptures = false
    /// Files kept in the app for the Mac (`CaptureArchive`), read when the section appears.
    @State private var captureUsage: (files: Int, bytes: Int64) = (0, 0)
    @Environment(\.dismiss) private var dismiss
    @State private var showsDevelop = false
    @ObservedObject private var library = LUTLibrary.shared
    @State private var isImporting = false
    @State private var isImportingFiles = false
    @State private var importMessage: String?
    /// The import being renamed, and the text field's contents.
    @State private var renaming: String?
    @State private var newName = ""
    @State private var rawSupport: [CameraRawSupport]?
    @State private var isSurveying = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("並べ替え・隠したレシピ") { RecipeOrderView() }
                } header: {
                    Text("レシピ")
                } footer: {
                    Text("ルックや調整、名前は、カメラ画面のレシピの帯を長押しして変える。")
                }
                importSection
                Section {
                    LabeledContent("バージョン", value: AppVersion.label)
                        .monospacedDigit()
                        .textSelection(.enabled)
                } header: {
                    Text("このアプリ")
                } footer: {
                    Text("ビルドした commit と日付。+ は commit していない変更を含むビルド。保存する HEIC にも書き込む。")
                }
                if AppPreferences.hasDevelopmentSettings {
                    developmentSection
                    rawSupportSection
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .sheet(isPresented: $showsDevelop) { DevelopView() }
        }
    }

    /// Debug builds only: the App Store build neither saves DNGs nor shows the status line.
    private var developmentSection: some View {
        Section {
            Toggle("DNG も写真ライブラリに保存", isOn: $saveDNG)
            Toggle("プレビューのコマも保存（PNG）", isOn: $savePreviewFrame)
            Toggle("iPhone の写真も保存（HEIC）", isOn: $saveIPhonePhoto)
            Toggle("Mac に取り出せるよう端末にも残す", isOn: $keepCaptures)
            if captureUsage.files > 0 {
                Button(
                    "端末に残したファイルを消す（\(captureUsage.files) 個、\(ByteCountFormatter.string(fromByteCount: captureUsage.bytes, countStyle: .file))）",
                    role: .destructive
                ) {
                    try? AppPreferences.captureArchive.removeAll()
                    captureUsage = AppPreferences.captureArchive.usage()
                }
            }
            Toggle("カメラ画面に状態を出す", isOn: $showStatus)
            Button("DNG を選んで現像し直す") { showsDevelop = true }
        } header: {
            Text("開発用")
        } footer: {
            Text(
                "Debug ビルドだけに出る。プレビューのコマは、シャッターを押したときに画面に出していた元の映像で、写真とプレビューの明るさを比べるため（#65）。iPhone の写真は、iPhone が自分で仕上げた写真で、ホワイトバランスを比べるため（#71）。どちらも DNG と同じ名前で保存する。端末にも残すと、写真ライブラリに保存したものと同じファイルをアプリの中にも書き、Mac からケーブルで取り出せる（scripts/pull_captures.sh）。写真ライブラリのものは消えない。状態は RAW のサイズや保存の結果。失敗したときは、オフでも短く知らせる。"
            )
        }
        .onAppear { captureUsage = AppPreferences.captureArchive.usage() }
    }

    /// Development check: which cameras give Bayer RAW / ProRAW (`CameraSurvey`).
    private var rawSupportSection: some View {
        Section {
            Button(isSurveying ? "調べています…" : "調べる") {
                isSurveying = true
                Task {
                    rawSupport = await CameraSurvey.run()
                    isSurveying = false
                }
            }
            .disabled(isSurveying)
            if let rawSupport {
                if rawSupport.isEmpty {
                    Text("カメラが見つかりません")
                }
                ForEach(rawSupport) { camera in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(camera.name)
                        if let error = camera.error {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        } else {
                            Text("Bayer RAW \(camera.bayerRAW ? "○" : "×")　ProRAW \(camera.proRAW ? "○" : "×")")
                                .font(.footnote.monospaced())
                            if !camera.maxPhotoSize.isEmpty {
                                Text("写真の最大 \(camera.maxPhotoSize)")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("カメラの RAW 対応（開発用）")
        } footer: {
            Text("インカメラや超広角・望遠で RAW が撮れるかを調べる。撮影には影響しない。")
        }
    }

    /// Import .cube files from the Files app; swipe to delete. Each joins the looks and gets a recipe
    /// on the strip (the LUT's recipe).
    private var importSection: some View {
        Section {
            Button(isImportingFiles ? "読み込んでいます…" : "LUT を読み込む…") { isImporting = true }
                .disabled(isImportingFiles)
            ForEach(library.names, id: \.self) { name in
                Button {
                    newName = library.displayName(for: name)
                    renaming = name
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(library.displayName(for: name)).foregroundStyle(.primary)
                        if library.displayName(for: name) != name {
                            Text(name).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onDelete { offsets in
                // Take the names first: each delete refreshes the list and shifts the offsets.
                let targets = offsets.map { library.names[$0] }
                for name in targets { library.delete(name) }
            }
            if let importMessage {
                Text(importMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("LUT の読み込み")
        } footer: {
            Text(
                "3D LUT（.cube）を読み込み、ルックに足す。その LUT を使うレシピもカメラ画面の帯に並ぶ。F-Log2 用と S-Log3（S-Gamut3.Cine / S-Gamut3）用に対応し、何用かはファイル名と中身の書き込みから判定する。判定できないものや未対応のものは読み込まない。カメラメーカーが配る F-Log2 用 LUT もそのまま使える。"
            )
        }
        .fileImporter(
            isPresented: $isImporting, allowedContentTypes: [LUTLibrary.cubeType], allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task {
                    isImportingFiles = true
                    defer { isImportingFiles = false }
                    importMessage = await library.importFiles(urls).lines.joined(separator: "\n")
                }
            case .failure(let error):
                importMessage = error.localizedDescription
            }
        }
        .alert("名前を変える", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("名前", text: $newName)
            Button("保存") {
                if let renaming { library.rename(renaming, to: newName) }
                renaming = nil
            }
            Button("キャンセル", role: .cancel) { renaming = nil }
        } message: {
            Text("空にすると、ファイル名に戻ります。")
        }
    }
}
