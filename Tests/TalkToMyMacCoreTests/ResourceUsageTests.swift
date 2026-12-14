import XCTest
@testable import TalkToMyMacCore

final class ResourceUsageTests: XCTestCase {

    private func snapshot(cpu: Double = 0, energy: Double = 0, gpu: Double? = nil,
                          memory: Int64 = 0, neural: Int64 = 0) -> ResourceSnapshot {
        ResourceSnapshot(cpuSeconds: cpu, energyJoules: energy, gpuSeconds: gpu,
                         memoryBytes: memory, neuralMemoryBytes: neural)
    }

    func testCountersAddUpAcrossClips() {
        var usage = ResourceUsage()
        usage.add(from: snapshot(cpu: 10, energy: 5, gpu: 1), to: snapshot(cpu: 12, energy: 6, gpu: 1.5))
        // Work between clips (12 → 20) isn't the model's, so it isn't counted.
        usage.add(from: snapshot(cpu: 20, energy: 9, gpu: 4), to: snapshot(cpu: 21, energy: 9.5, gpu: 4.25))
        XCTAssertEqual(usage.cpuSeconds, 3, accuracy: 1e-9)
        XCTAssertEqual(usage.energyJoules, 1.5, accuracy: 1e-9)
        XCTAssertEqual(usage.gpuSeconds!, 0.75, accuracy: 1e-9)
    }

    func testPeaksKeepTheHighestReading() {
        var usage = ResourceUsage()
        usage.observe(snapshot(memory: 100, neural: 7))
        usage.observe(snapshot(memory: 300, neural: 2))
        usage.observe(snapshot(memory: 200))
        XCTAssertEqual(usage.peakMemoryBytes, 300)
        XCTAssertEqual(usage.peakNeuralMemoryBytes, 7)
    }

    func testUnavailableGPUTimeStaysUnavailable() {
        var usage = ResourceUsage()
        usage.add(from: snapshot(cpu: 1), to: snapshot(cpu: 2))
        XCTAssertNil(usage.gpuSeconds)
    }

    /// A service process can exit between readings, making the summed counters drop.
    func testCountersNeverGoBackwards() {
        var usage = ResourceUsage()
        usage.add(from: snapshot(cpu: 10, energy: 10, gpu: 10), to: snapshot(cpu: 1, energy: 1, gpu: 1))
        XCTAssertEqual(usage.cpuSeconds, 0)
        XCTAssertEqual(usage.energyJoules, 0)
        XCTAssertEqual(usage.gpuSeconds, 0)
    }

    func testSnapshotsOfSeveralProcessesAddUp() {
        let sum = snapshot(cpu: 1, energy: 2, memory: 3, neural: 4) + snapshot(cpu: 10, energy: 20, gpu: 5, memory: 30, neural: 40)
        XCTAssertEqual(sum, snapshot(cpu: 11, energy: 22, gpu: 5, memory: 33, neural: 44))
    }
}
