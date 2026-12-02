import XCTest

@testable import FilmSimCore

final class CaptureArchiveTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureArchiveTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Captures", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    func testAnEmptyArchiveHasNothingAndRemovesQuietly() throws {
        let archive = CaptureArchive(directory: directory)
        XCTAssertEqual(archive.usage().files, 0)
        XCTAssertEqual(archive.usage().bytes, 0)
        XCTAssertNoThrow(try archive.removeAll())
    }

    func testWritesEachFileUnderItsNameAndCountsThem() throws {
        let archive = CaptureArchive(directory: directory)
        let stem = "FilmSim 20261202-120000-001"
        try archive.write([
            (name: stem + ".DNG", data: Data(count: 100)),
            (name: stem + " preview.PNG", data: Data(count: 20))
        ])
        try archive.write([(name: stem + " iphone.HEIC", data: Data(count: 3))])
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
            [stem + " iphone.HEIC", stem + " preview.PNG", stem + ".DNG"])
        XCTAssertEqual(archive.usage().files, 3)
        XCTAssertEqual(archive.usage().bytes, 123)
    }

    /// What `scripts/pull_captures.sh --clear` leaves behind does not count.
    func testHiddenFilesDoNotCount() throws {
        let archive = CaptureArchive(directory: directory)
        try archive.write([(name: ".cleared", data: Data())])
        XCTAssertEqual(archive.usage().files, 0)
    }

    func testWritingAgainReplacesTheFile() throws {
        let archive = CaptureArchive(directory: directory)
        try archive.write([(name: "a.DNG", data: Data(count: 10))])
        try archive.write([(name: "a.DNG", data: Data(count: 4))])
        XCTAssertEqual(archive.usage().files, 1)
        XCTAssertEqual(archive.usage().bytes, 4)
    }

    func testRemoveAllEmptiesItAndWritingStartsAgain() throws {
        let archive = CaptureArchive(directory: directory)
        try archive.write([(name: "a.DNG", data: Data(count: 10))])
        try archive.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        try archive.write([(name: "b.DNG", data: Data(count: 1))])
        XCTAssertEqual(archive.usage().files, 1)
    }
}
