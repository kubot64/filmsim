import XCTest

@testable import FilmSimCore

final class FocalLengthTests: XCTestCase {
    func testStoredFallsBackToDefault() {
        let defaults = UserDefaults(suiteName: "FocalLengthTests")!
        defaults.removePersistentDomain(forName: "FocalLengthTests")
        XCTAssertEqual(FocalLength.stored(in: defaults), .mm35)
        defaults.set(50, forKey: FocalLength.storageKey)
        XCTAssertEqual(FocalLength.stored(in: defaults), .mm35)
        defaults.set(28, forKey: FocalLength.storageKey)
        XCTAssertEqual(FocalLength.stored(in: defaults), .mm28)
    }
}
