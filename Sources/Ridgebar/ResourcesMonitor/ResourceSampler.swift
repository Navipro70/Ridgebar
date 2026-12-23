import Foundation
import IOKit

/// Keep Mach, libproc, IORegistry and filesystem work off the UI actor.
actor ResourceSampler {
    private var previousTicks: [UInt32] = []
    private var previous: ActivityCounters?

    func summary() -> ResourceSummary {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ticks = Self.cpuTicks(host)
        let cpu = ProcessorLoad.delta(ticks, from: previousTicks)
        previousTicks = ticks

        var average = 0.0
        return ResourceSummary(
            cpu: cpu,
            gpu: GraphicsLoad.current(),
            memory: Self.memory(host),
            disk: Self.disk(),
            loadAverage: getloadavg(&average, 1) == 1 ? average : nil
        )
    }

    func details() -> ResourceDetails {
        let counters = ActivityCounters.read()
        let processes = counters.ranked(since: previous)
        previous = counters
        var swap = xsw_usage()
        var pressure: Int32 = 0
        var swapSize = MemoryLayout.size(ofValue: swap)
        var pressureSize = MemoryLayout.size(ofValue: pressure)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var result = processes
        result.uptime = ProcessInfo.processInfo.systemUptime
        result.version = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            result.swap = Double(swap.xsu_used) / MemoryUsage.unit
        }
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &pressureSize, nil, 0) == 0 {
            result.pressure = pressure
        }
        result.address = NetworkCounter.localAddress()
        return result
    }

    static func chipName() -> String {
        var bytes = [UInt8](repeating: 0, count: 256)
        var size = bytes.count
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "Mac" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            .replacingOccurrences(of: "Apple ", with: "")
    }

    private static func cpuTicks(_ host: host_t) -> [UInt32] {
        var processorCount: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processorCount, &info, &count) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        }
        guard count == processorCount * UInt32(CPU_STATE_MAX) else { return [] }
        return UnsafeBufferPointer(start: info, count: Int(count)).map(UInt32.init(bitPattern:))
    }

    private static func memory(_ host: host_t) -> MemoryUsage? {
        var stats = vm_statistics64()
        let count = MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride
        var size = mach_msg_type_number_t(count)
        let status = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: count) {
                host_statistics64(host, HOST_VM_INFO64, $0, &size)
            }
        }
        var pageSize: vm_size_t = 0
        guard status == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let page = Double(pageSize) / MemoryUsage.unit
        return MemoryUsage(
            total: Double(ProcessInfo.processInfo.physicalMemory) / MemoryUsage.unit,
            apps: max(0, Double(stats.internal_page_count) - Double(stats.purgeable_count)) * page,
            wired: Double(stats.wire_count) * page,
            compressed: Double(stats.compressor_page_count) * page,
            cached: (Double(stats.external_page_count) + Double(stats.purgeable_count)) * page
        )
    }

    private static func disk() -> (available: Double, total: Double)? {
        let volume = URL(fileURLWithPath: "/")
        guard let values = try? volume.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity,
              total > 0, (0...total).contains(available) else { return nil }
        return (Double(available) / 1e9, Double(total) / 1e9)
    }
}

extension GraphicsLoad {
    static func current() -> Self {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return Self() }
        defer { IOObjectRelease(service) }
        guard let stats = registryValue(service, "PerformanceStatistics") as? [String: Any] else { return Self() }
        func percentage(_ key: String) -> Double? {
            guard let value = stats[key] as? Double, (0...100).contains(value) else { return nil }
            return value
        }
        return Self(
            utilization: percentage("Device Utilization %"),
            renderer: percentage("Renderer Utilization %"),
            tiler: percentage("Tiler Utilization %"),
            memory: (stats["In use system memory"] as? UInt64).map { Double($0) / MemoryUsage.unit }
        )
    }
}

struct GraphicsClient {
    let pid: Int32
    let name: String
    let nanoseconds: UInt64

    /// A process may have many clients. Keep their counters separate until after subtraction.
    static func read() -> [UInt64: Self] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var children: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(children) }

        var clients: [UInt64: Self] = [:]
        while case let child = IOIteratorNext(children), child != 0 {
            defer { IOObjectRelease(child) }
            var id: UInt64 = 0
            guard let usage = registryValue(child, "AppUsage") as? [[String: Any]], !usage.isEmpty,
                  let creator = registryValue(child, "IOUserClientCreator") as? String,
                  IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS else { continue }
            clients[id] = parse(creator: creator, usage: usage)
        }
        return clients
    }

    static func parse(creator: String, usage: [[String: Any]]) -> Self? {
        guard creator.hasPrefix("pid ") else { return nil }
        let parts = creator.dropFirst(4).split(separator: ",", maxSplits: 1)
        guard parts.count == 2, let pid = Int32(parts[0]), pid > 0 else { return nil }
        let name = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !usage.isEmpty else { return nil }
        var elapsed: UInt64 = 0
        for item in usage {
            guard let value = item["accumulatedGPUTime"] as? UInt64, value <= UInt64.max - elapsed else { return nil }
            elapsed += value
        }
        return Self(pid: pid, name: name, nanoseconds: elapsed)
    }
}

private func registryValue(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}
