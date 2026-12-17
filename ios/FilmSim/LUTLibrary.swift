import FilmSimCore
import Foundation
import UniformTypeIdentifiers

/// LUTs the user imported from the Files app, kept in Application Support/ImportedLUTs.
/// The look pickers list `names`; `Developer` loads the files into the pipeline.
@MainActor
final class LUTLibrary: ObservableObject {
    static let shared = LUTLibrary()

    static let cubeType = UTType(filenameExtension: "cube", conformingTo: .data) ?? .data

    @Published private(set) var names: [String] = []
    /// Names the user gave the imports, kept across launches.
    @Published private(set) var displayNames = LUTDisplayNames.decoded(
        from: UserDefaults.standard.data(forKey: LUTDisplayNames.storageKey) ?? Data()
    )

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ImportedLUTs", isDirectory: true)
    }()

    private init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        refresh()
    }

    /// One line per file, for the settings screen.
    struct ImportReport {
        var lines: [String] = []
    }

    /// Each file must parse as a 3D LUT and name what it was made for (`LUTInputDetection`);
    /// anything else is refused, not guessed. A LUT for S-Log3 is re-baked to take F-Log2 codes
    /// first, so the pipeline never needs to know. A file with the same name replaces the
    /// earlier import.
    func importFiles(_ urls: [URL]) async -> ImportReport {
        let targetFolder = folder
        let (lines, importedNames) = await Task.detached(priority: .userInitiated) {
            var lines: [String] = []
            var importedNames: [String] = []
            for url in urls {
                let file = url.lastPathComponent
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                // Check the size before reading, so a huge file cannot use up memory.
                let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard bytes <= CubeLUT.maxFileBytes else {
                    lines.append("\(file)：読み込みませんでした。\(CubeLUT.ParseError.tooLarge.message)"); continue
                }
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                    lines.append("\(file)：読めません"); continue
                }
                guard data.count <= CubeLUT.maxFileBytes else {
                    lines.append("\(file)：読み込みませんでした。\(CubeLUT.ParseError.tooLarge.message)"); continue
                }
                guard let text = String(data: data, encoding: .utf8) else {
                    lines.append("\(file)：読み込みませんでした。\(CubeLUT.ParseError.invalidUTF8.message)")
                    continue
                }
                let lut: CubeLUT
                do {
                    lut = try CubeLUT(text: text)
                } catch let error as CubeLUT.ParseError {
                    lines.append("\(file)：読み込みませんでした。\(error.message)"); continue
                } catch {
                    lines.append("\(file)：読めません"); continue
                }
                switch LUTInputDetection.detect(fileName: file, cubeText: text) {
                case .unsupported(let reason):
                    lines.append("\(file)：読み込みませんでした。\(reason.message)")
                case .supported(let input):
                    let name = ImportedLUT.name(forFileName: file)
                    let stored = input == .fLog2 ? text : lut.convertedToFLog2(from: input).cubeText
                    let dest = targetFolder.appendingPathComponent(name).appendingPathExtension("cube")
                    do {
                        try stored.write(to: dest, atomically: true, encoding: .utf8)
                        importedNames.append(name)
                        lines.append("\(file)：\(input.displayName) 用として読み込みました")
                    } catch {
                        lines.append("\(file)：保存できません（\(error.localizedDescription)）")
                    }
                }
            }
            return (lines, importedNames)
        }.value
        for name in importedNames {
            RecipeStore.shared.lutImported(named: name, displayName: displayName(for: name))
        }
        refresh()
        Developer.shared.reloadImportedLUTs()
        return ImportReport(lines: lines)
    }

    /// The label shown in the pickers and the list.
    func displayName(for name: String) -> String {
        displayNames.displayName(for: name)
    }

    /// Only the label changes; recipes keep the stored name, so the chosen look stays chosen.
    func rename(_ name: String, to newName: String) {
        let old = displayName(for: name)
        displayNames.rename(name, to: newName)
        RecipeStore.shared.lutRenamed(named: name, from: old, to: displayName(for: name))
        UserDefaults.standard.set(displayNames.encoded, forKey: LUTDisplayNames.storageKey)
    }

    func delete(_ name: String) {
        displayNames.remove(name)
        UserDefaults.standard.set(displayNames.encoded, forKey: LUTDisplayNames.storageKey)
        try? FileManager.default.removeItem(at: fileURL(for: name))
        RecipeStore.shared.lutDeleted(named: name)
        refresh()
        Developer.shared.reloadImportedLUTs()
    }

    /// The file of an import that is still in the list, for `Developer` to read.
    func fileURL(forImported name: String) -> URL? {
        names.contains(name) ? fileURL(for: name) : nil
    }

    private func fileURL(for name: String) -> URL {
        folder.appendingPathComponent(name).appendingPathExtension("cube")
    }

    private func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        names =
            files
            .filter { $0.pathExtension.lowercased() == "cube" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

extension CubeLUT.ParseError {
    /// Japanese reason shown when an import is refused.
    fileprivate var message: String {
        switch self {
        case .missingSize: return "3D LUT（.cube）ではありません"
        case .badSize: return "LUT の大きさが対応範囲（\(CubeLUT.sizeRange.lowerBound)〜\(CubeLUT.sizeRange.upperBound)）の外か、読めません"
        case .badRowCount(let expected, let got): return "数値の行の数が合いません（\(expected) 行のはずが \(got) 行）"
        case .unsupported1D: return "1D LUT には対応していません"
        case .unsupportedDomain: return "入力の範囲（DOMAIN）が 0〜1 以外の LUT には対応していません"
        case .badValue: return "数値として読めない値か、大きすぎる値が入っています"
        case .invalidUTF8: return "UTF-8 のテキストファイルではありません"
        case .tooLarge: return "ファイルが大きすぎます"
        }
    }
}

extension LUTInputDetection.UnsupportedReason {
    /// Japanese reason shown when an imported LUT's input log cannot be used.
    fileprivate var message: String {
        switch self {
        case .fLog2C: return "F-Log2 C 用の LUT には対応していません"
        case .bothFLog2AndSLog3: return "F-Log2 と S-Log3 の両方が書かれていて、どちら用か判定できません"
        case .ambiguousSLog3Gamut: return "S-Log3 用ですが、S-Gamut3.Cine か S-Gamut3 かが判定できません"
        case .fLog1: return "F-Log（初代）用の LUT には対応していません。F-Log2 用を使ってください"
        case .otherLog(let name): return "\(name) 用の LUT には対応していません"
        case .unknown: return "何用の LUT か判定できません。ファイル名か中身に F-Log2 か S-Log3 と書いてある LUT だけ読み込めます"
        }
    }
}
