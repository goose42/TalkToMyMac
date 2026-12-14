import Darwin
import Foundation
import IOKit
import TalkToMyMacCore

/// Reads what processes have used, from the same counters Activity Monitor shows. Works without
/// admin rights for this user's processes. Neural Engine utilization isn't available that way,
/// only the memory it holds.
enum ProcessResources {
    /// The processes' usage added together. Any that have exited, or can't be read, count as nothing.
    static func snapshot(of pids: [pid_t]) -> ResourceSnapshot {
        let gpu = gpuSeconds(of: Set(pids))
        let total = pids.compactMap(usage).reduce(empty, +)
        return ResourceSnapshot(cpuSeconds: total.cpuSeconds, energyJoules: total.energyJoules, gpuSeconds: gpu,
                                memoryBytes: total.memoryBytes, neuralMemoryBytes: total.neuralMemoryBytes)
    }

    /// Just the memory, which is cheap enough to poll.
    static func memorySnapshot(of pids: [pid_t]) -> ResourceSnapshot {
        pids.compactMap(usage).reduce(empty, +)
    }

    /// Every running process whose executable has this name.
    static func pids(named name: String) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return pids.prefix(Int(max(count, 0))).filter { pid in
            var buffer = [UInt8](repeating: 0, count: 256)
            let length = proc_name(pid, &buffer, UInt32(buffer.count))
            return String(decoding: buffer.prefix(Int(max(length, 0))), as: UTF8.self) == name
        }
    }

    private static let empty = ResourceSnapshot(cpuSeconds: 0, energyJoules: 0, gpuSeconds: nil,
                                                memoryBytes: 0, neuralMemoryBytes: 0)

    private static func usage(of pid: pid_t) -> ResourceSnapshot? {
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard result == 0 else { return nil }
        return ResourceSnapshot(
            cpuSeconds: Double(info.ri_user_time + info.ri_system_time) * secondsPerTick,
            energyJoules: Double(info.ri_energy_nj) / 1e9,
            gpuSeconds: nil,
            memoryBytes: Int64(info.ri_phys_footprint),
            neuralMemoryBytes: Int64(info.ri_neural_footprint))
    }

    /// CPU times are in Mach ticks, which aren't nanoseconds on Apple silicon.
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
    }()

    /// GPU time used by the processes, from the graphics driver's entry for each app using it.
    /// The entries are undocumented, so this is nil if none can be read at all; a process
    /// without one hasn't used the GPU.
    private static func gpuSeconds(of pids: Set<pid_t>) -> Double? {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(accelerators) }

        var nanoseconds: UInt64 = 0
        var foundAny = false
        forEach(in: accelerators) { accelerator in
            var clients: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &clients) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(clients) }
            forEach(in: clients) { client in
                // "pid 425, WindowServer"
                guard let creator = property("IOUserClientCreator", of: client) as? String,
                      let pid = creator.split(separator: ",").first?.split(separator: " ").last.flatMap({ pid_t($0) }),
                      let usage = property("AppUsage", of: client) as? [[String: Any]] else { return }
                foundAny = true
                guard pids.contains(pid) else { return }
                for entry in usage {
                    nanoseconds += (entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0
                }
            }
        }
        return foundAny ? Double(nanoseconds) / 1e9 : nil
    }

    private static func property(_ name: String, of entry: io_object_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func forEach(in iterator: io_iterator_t, _ body: (io_object_t) -> Void) {
        while case let object = IOIteratorNext(iterator), object != 0 {
            body(object)
            IOObjectRelease(object)
        }
    }
}
