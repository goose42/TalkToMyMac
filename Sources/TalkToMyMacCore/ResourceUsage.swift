/// One reading of what a process (or several, added together) has used so far.
public struct ResourceSnapshot: Equatable, Sendable {
    /// Running totals since the process started.
    public let cpuSeconds: Double
    public let energyJoules: Double
    /// Nil where macOS doesn't report it.
    public let gpuSeconds: Double?
    /// What the process holds right now.
    public let memoryBytes: Int64
    public let neuralMemoryBytes: Int64

    public init(cpuSeconds: Double, energyJoules: Double, gpuSeconds: Double?,
                memoryBytes: Int64, neuralMemoryBytes: Int64) {
        self.cpuSeconds = cpuSeconds
        self.energyJoules = energyJoules
        self.gpuSeconds = gpuSeconds
        self.memoryBytes = memoryBytes
        self.neuralMemoryBytes = neuralMemoryBytes
    }

    public static func + (lhs: Self, rhs: Self) -> Self {
        let gpu = [lhs.gpuSeconds, rhs.gpuSeconds].compactMap { $0 }
        return Self(cpuSeconds: lhs.cpuSeconds + rhs.cpuSeconds,
                    energyJoules: lhs.energyJoules + rhs.energyJoules,
                    gpuSeconds: gpu.isEmpty ? nil : gpu.reduce(0, +),
                    memoryBytes: lhs.memoryBytes + rhs.memoryBytes,
                    neuralMemoryBytes: lhs.neuralMemoryBytes + rhs.neuralMemoryBytes)
    }
}

/// What a model used while transcribing a comparison's recordings. Built up clip by clip, so
/// loading, pauses and anything else between clips isn't counted.
public struct ResourceUsage: Equatable, Codable, Sendable {
    public private(set) var cpuSeconds: Double = 0
    public private(set) var energyJoules: Double = 0
    /// Nil if GPU time was never reported.
    public private(set) var gpuSeconds: Double?
    public private(set) var peakMemoryBytes: Int64 = 0
    public private(set) var peakNeuralMemoryBytes: Int64 = 0
    /// How long the model took to load; nil if it wasn't loaded for the comparison.
    public var loadSeconds: Double?

    public init() {}

    /// Counts what was used between two readings taken around a clip.
    public mutating func add(from start: ResourceSnapshot, to end: ResourceSnapshot) {
        cpuSeconds += max(0, end.cpuSeconds - start.cpuSeconds)
        energyJoules += max(0, end.energyJoules - start.energyJoules)
        if let before = start.gpuSeconds, let after = end.gpuSeconds {
            gpuSeconds = (gpuSeconds ?? 0) + max(0, after - before)
        }
        observe(start)
        observe(end)
    }

    /// Raises the peaks to this reading's, if it's higher.
    public mutating func observe(_ snapshot: ResourceSnapshot) {
        peakMemoryBytes = max(peakMemoryBytes, snapshot.memoryBytes)
        peakNeuralMemoryBytes = max(peakNeuralMemoryBytes, snapshot.neuralMemoryBytes)
    }
}
