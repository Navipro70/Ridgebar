import Foundation

struct ActivityCounters {
    var ticks: UInt64
    var nanoseconds: UInt64
    var processes: [Int32: ProcessCounter] = [:]
    var clients: [UInt64: GraphicsClient] = [:]
    var interfaces: [UInt16: NetworkCounter] = [:]

    static func read() -> Self {
        Self(ticks: mach_absolute_time(), nanoseconds: DispatchTime.now().uptimeNanoseconds,
             processes: ProcessCounter.read(), clients: GraphicsClient.read(), interfaces: NetworkCounter.read())
    }

    func ranked(since previous: Self?) -> ResourceDetails {
        var result = ResourceDetails(processCount: processes.count)
        result.memory = Self.top(processes.lazy.map { (key: $0.key, value: $0.value.footprint) })
        guard let previous, nanoseconds > previous.nanoseconds, ticks > previous.ticks else {
            result.collecting = true
            return result
        }
        let seconds = Double(nanoseconds - previous.nanoseconds) / 1e9
        if !processes.isEmpty {
            // libproc times are Mach ticks. One busy core is 100%, independent of core count.
            var cpu: [Int32: Double] = [:]
            for (pid, current) in processes {
                guard let old = previous.processes[pid], old.start == current.start,
                      current.ticks > old.ticks else { continue }
                cpu[pid] = 100 * Double(current.ticks - old.ticks) / Double(ticks - previous.ticks)
            }
            result.cpu = Self.top(cpu)
        }
        if !clients.isEmpty {
            var gpu: [Int32: Double] = [:]
            var names: [Int32: String] = [:]
            for (id, current) in clients {
                guard let old = previous.clients[id], old.pid == current.pid,
                      current.nanoseconds > old.nanoseconds else { continue }
                // API work can overlap. Report measured milliseconds per second, never a device share.
                gpu[current.pid, default: 0] += Double(current.nanoseconds - old.nanoseconds) / 1e6 / seconds
                names[current.pid] = current.name
            }
            result.gpu = Self.top(gpu, names: names)
        }
        for (index, current) in interfaces {
            guard let old = previous.interfaces[index], current.received >= old.received, current.sent >= old.sent else { continue }
            let rates = result.network ?? (received: 0, sent: 0)
            result.network = (rates.received + Double(current.received - old.received) / seconds,
                              rates.sent + Double(current.sent - old.sent) / seconds)
        }
        return result
    }

    private typealias Value = (key: Int32, value: Double)

    private static func top(_ values: some Sequence<Value>, names: [Int32: String] = [:]) -> [ResourceProcess] {
        func higher(_ lhs: Value, _ rhs: Value) -> Bool {
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }
        var best = [Value]()
        for candidate in values {
            if best.count == 6, let last = best.last, !higher(candidate, last) { continue }
            let index = best.firstIndex { higher(candidate, $0) } ?? best.endIndex
            best.insert(candidate, at: index)
            if best.count > 6 { best.removeLast() }
        }
        return best.map { pid, value in
            ResourceProcess(id: pid, name: names[pid] ?? ProcessCounter.name(pid), value: value)
        }
    }
}

struct ProcessCounter {
    let start: UInt64
    let ticks: UInt64
    let footprint: Double

    static func read() -> [Int32: Self] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [:] }
        var pids = [Int32](repeating: 0, count: Int(count) + 128)
        let size = Int32(pids.count * MemoryLayout<Int32>.stride)
        let found = proc_listallpids(&pids, size)
        guard found > 0 else { return [:] }
        var counters: [Int32: Self] = [:]
        for pid in pids.prefix(Int(found)) where pid > 0 {
            var info = rusage_info_v0()
            let status = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
                }
            }
            guard status == 0 else { continue }
            counters[pid] = Self(start: info.ri_proc_start_abstime, ticks: info.ri_user_time + info.ri_system_time,
                                 footprint: Double(info.ri_phys_footprint) / MemoryUsage.unit)
        }
        return counters
    }

    static func name(_ pid: Int32) -> String {
        var bytes = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid, &bytes, UInt32(bytes.count))
        guard length > 0 else { return "PID \(pid)" }
        return String(decoding: bytes.prefix(Int(length)), as: UTF8.self)
    }
}

struct NetworkCounter {
    let received: UInt64
    let sent: UInt64

    /// Read 64-bit counters for physical interfaces only, excluding tunnels and loopback.
    static func read() -> [UInt16: Self] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return [:] }
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes { bytes in
            sysctl(&mib, 6, bytes.baseAddress, &length, nil, 0)
        }
        guard status == 0 else { return [:] }
        var counters: [UInt16: Self] = [:]
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var offset = 0
            while offset + 4 <= length {
                let size = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard size >= 4, offset + size <= length else { break }
                defer { offset += size }
                guard bytes[offset + 3] == RTM_IFINFO2, size >= MemoryLayout<if_msghdr2>.size else { continue }
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                guard header.ifm_flags & IFF_UP != 0, if_indextoname(UInt32(header.ifm_index), &name) != nil,
                      name.string.hasPrefix("en") else { continue }
                counters[header.ifm_index] = Self(received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
            }
        }
        return counters
    }

    static func localAddress() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let addresses else { return nil }
        defer { freeifaddrs(addresses) }
        for ptr in sequence(first: addresses, next: { $0.pointee.ifa_next }) {
            let item = ptr.pointee
            guard let address = item.ifa_addr, address.pointee.sa_family == AF_INET,
                  item.ifa_flags & UInt32(IFF_UP) != 0, String(cString: item.ifa_name).hasPrefix("en") else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let status = getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                                     nil, 0, NI_NUMERICHOST)
            if status == 0 { return buffer.string }
        }
        return nil
    }
}

private extension Array where Element == CChar {
    var string: String { String(decoding: prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) }
}
