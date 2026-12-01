import XCTest

@testable import FilmSimCore

final class ExposureCompensationTests: XCTestCase {
    func testDialCoversPlusMinusThreeInThirds() {
        XCTAssertEqual(ExposureCompensation.dialThirds.count, 19)
        XCTAssertEqual(ExposureCompensation.dialThirds.first, -9)
        XCTAssertEqual(ExposureCompensation.dialThirds.last, 9)
    }

    func testThirdsRoundTrip() {
        for t in ExposureCompensation.dialThirds {
            XCTAssertEqual(ExposureCompensation.thirds(ExposureCompensation.ev(thirds: t)), t)
        }
        XCTAssertEqual(ExposureCompensation.thirds(-0.33), -1)
        XCTAssertEqual(ExposureCompensation.thirds(0.67), 2)
    }

    func testStepsAreThirdsOfAStop() {
        var ev: Float = 0
        ev = ExposureCompensation.stepped(ev, by: -1)
        XCTAssertEqual(ev, -1.0 / 3.0, accuracy: 1e-6)
        ev = ExposureCompensation.stepped(ev, by: -2)
        XCTAssertEqual(ev, -1, accuracy: 1e-6)
    }

    /// Float drift after many steps must not move the value off the 1/3 grid.
    func testRepeatedStepsStayOnTheGrid() {
        var ev: Float = 0
        for _ in 0..<7 { ev = ExposureCompensation.stepped(ev, by: 1) }
        for _ in 0..<7 { ev = ExposureCompensation.stepped(ev, by: -1) }
        XCTAssertEqual(ev, 0)
    }

    func testClampsToThreeStops() {
        XCTAssertEqual(ExposureCompensation.stepped(3, by: 1), 3)
        XCTAssertEqual(ExposureCompensation.stepped(-3, by: -1), -3)
        XCTAssertEqual(ExposureCompensation.stepped(2, by: 6), 3)
    }

    /// The camera is not asked for the compensation (#65): it is a gain in development.
    func testCompensationIsAGainOnTopOfBrightness() {
        var recipe = Recipe()
        recipe.exposureEV = 1
        recipe.wbShiftR = 3
        let base = Pipeline.inputGains(recipe: recipe, exposureCompensation: 0)
        let minusTwo = Pipeline.inputGains(recipe: recipe, exposureCompensation: -2)
        for i in 0..<3 { XCTAssertEqual(minusTwo[i], base[i] / 4, accuracy: 1e-12) }
    }

    func testLabels() {
        XCTAssertEqual(ExposureCompensation.label(0), "±0")
        XCTAssertEqual(ExposureCompensation.label(1.0 / 3.0), "+⅓")
        XCTAssertEqual(ExposureCompensation.label(-2.0 / 3.0), "−⅔")
        XCTAssertEqual(ExposureCompensation.label(1), "+1")
        XCTAssertEqual(ExposureCompensation.label(-4.0 / 3.0), "−1⅓")
        XCTAssertEqual(ExposureCompensation.label(3), "+3")
    }
}
