import CoreML
import XCTest
@testable import Transcription

final class ComputeUnitsOptionTests: XCTestCase {
    func testRawValuesRoundTripToMLComputeUnits() {
        XCTAssertEqual(ComputeUnitsOption(rawValue: "cpuOnly")?.mlComputeUnits, .cpuOnly)
        XCTAssertEqual(ComputeUnitsOption(rawValue: "cpuAndGPU")?.mlComputeUnits, .cpuAndGPU)
        XCTAssertEqual(ComputeUnitsOption(rawValue: "cpuAndNeuralEngine")?.mlComputeUnits, .cpuAndNeuralEngine)
        XCTAssertEqual(ComputeUnitsOption(rawValue: "all")?.mlComputeUnits, .all)
    }

    func testUnrecognizedNameIsNil() {
        XCTAssertNil(ComputeUnitsOption(rawValue: "gpuOnly"))
        XCTAssertNil(ComputeUnitsOption(rawValue: ""))
    }

    func testAllCasesCoversEveryMLComputeUnitsCaseUsedByTheApp() {
        // Guards against a future WhisperKit bump silently dropping a case this CLI
        // benchmark flag (`--audio-compute`/`--text-compute`) relies on.
        XCTAssertEqual(ComputeUnitsOption.allCases.count, 4)
    }
}
