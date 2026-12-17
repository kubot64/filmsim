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
                    lines.append("\(file)：読み込みませんでした。\(CubeLUT.ParseError.badValue("UTF-8 ではない").message)")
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
                    lines.append("\(file)：読み込みませんでした。\(reason)")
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
