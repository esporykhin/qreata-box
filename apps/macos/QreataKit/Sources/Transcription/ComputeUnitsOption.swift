import CoreML

/// CLI/benchmark-friendly names for `MLComputeUnits`, so `qreata-smoke transcribe` can pick
/// a compute-unit configuration per run (`--audio-compute`/`--text-compute`/`--mel-compute`)
/// without every caller needing to import CoreML directly. Kept pure and separate from
/// `WhisperKitEngineLive` (a "Live" file, excluded from coverage) so the string<->enum
/// mapping is unit-testable.
public enum ComputeUnitsOption: String, CaseIterable, Equatable {
    case cpuOnly
    case cpuAndGPU
    case cpuAndNeuralEngine
    case all

    public var mlComputeUnits: MLComputeUnits {
        switch self {
        case .cpuOnly: .cpuOnly
        case .cpuAndGPU: .cpuAndGPU
        case .cpuAndNeuralEngine: .cpuAndNeuralEngine
        case .all: .all
        }
    }
}
