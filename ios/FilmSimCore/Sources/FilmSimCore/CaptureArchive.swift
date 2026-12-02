import Foundation

/// The files of each shot kept in the app's own container, so a Mac can copy them over the cable
/// with `xcrun devicectl device copy from` (Debug builds, scripts/pull_captures.sh). The photo
/// library holds the same files, but only AirDrop gets them out of it.
///
/// Files go into one flat folder under the names they have in the photo library ("FilmSim
/// <time>.DNG", "… preview.PNG", "… iphone.HEIC"), which the research scripts pair by name.
public struct CaptureArchive: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Writes each file, creating the folder first. A file of the same name is replaced.
    public func write(_ files: [(name: String, data: Data)]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in files {
            try file.data.write(to: directory.appendingPathComponent(file.name), options: .atomic)
        }
    }

    /// How many files the folder holds and their total size. Zero when it does not exist. Hidden
    /// files are left out: scripts/pull_captures.sh --clear leaves one behind to empty the folder.
    public func usage() -> (files: Int, bytes: Int64) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
        var bytes: Int64 = 0
        for name in names {
            let attributes = try? FileManager.default.attributesOfItem(
                atPath: directory.appendingPathComponent(name).path)
            bytes += (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        return (names.count, bytes)
    }

    /// Deletes the folder and everything in it. Nothing to do when it does not exist.
    public func removeAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
