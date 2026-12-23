import Foundation
import Observation

@MainActor @Observable
final class ResourceStore {
    let demo: Bool
    let chip: String
    private(set) var summary = ResourceSummary()
    private(set) var details: ResourceDetails?
    private(set) var cpuHistory: [Double] = []
    private(set) var gpuHistory: [Double] = []

    var cpu: Double { summary.cpu?.total ?? 0 }
    var gpu: Double? { summary.gpu.utilization }
    var freeRAM: Double { summary.memory?.available ?? 0 }
    var freeDisk: Double { summary.disk?.available ?? 0 }

    var detailed = false {
        didSet {
            if detailed != oldValue { updateDetailSampling() }
        }
    }

    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?

    init(demo: Bool) {
        self.demo = demo
        chip = demo ? "M4 Pro" : ResourceSampler.chipName()
        if demo {
            summary = .example
            details = .example
            cpuHistory = [16, 11, 19, 63, 24, 21, 40, 13, 19, 10, 23, 16, 22, 30, 17, 16]
            gpuHistory = [5, 6, 12, 5, 21, 8, 2, 32, 54, 29, 15, 7, 13, 12, 6, 8]
        }
    }

    func start() {
        guard !demo, summaryTask == nil else { return }
        summaryTask = Task(priority: .utility) { [weak self] in
            let sampler = ResourceSampler()
            var first = true
            while !Task.isCancelled {
                let sample = await sampler.summary()
                guard self != nil, !Task.isCancelled else { return }
                self?.publish(sample)
                try? await Task.sleep(for: first ? .milliseconds(450) : .seconds(2))
                first = false
            }
        }
        updateDetailSampling()
    }

    private func publish(_ sample: ResourceSummary) {
        summary = sample
        if let cpu = sample.cpu { cpuHistory.record(cpu.total) }
        else { cpuHistory = [] }
        if let gpu = sample.gpu.utilization { gpuHistory.record(gpu) }
        else { gpuHistory = [] }
    }

    func stop() {
        summaryTask?.cancel()
        summaryTask = nil
        updateDetailSampling()
    }

    private func updateDetailSampling() {
        guard !demo else { return }
        detailTask?.cancel()
        detailTask = nil
        details = nil
        guard detailed, summaryTask != nil else { return }
        detailTask = Task(priority: .utility) { [weak self] in
            let sampler = ResourceSampler()
            var first = true
            while !Task.isCancelled {
                let sample = await sampler.details()
                guard !Task.isCancelled, self != nil else { return }
                self?.details = sample
                try? await Task.sleep(for: first ? .milliseconds(450) : .seconds(2))
                first = false
            }
        }
    }
}

private extension Array where Element == Double {
    mutating func record(_ sample: Double) {
        if count == 60 { removeFirst() }
        append(sample)
    }
}

struct ResourceSummary {
    var cpu: ProcessorLoad?
    var gpu = GraphicsLoad()
    var memory: MemoryUsage?
    var disk: (available: Double, total: Double)?
    var loadAverage: Double?
}

struct ProcessorLoad {
    let user: Double
    let system: Double
    let cores: [Double]
    var total: Double { min(100, user + system) }

    static func delta(_ current: [UInt32], from previous: [UInt32]) -> Self? {
        let states = Int(CPU_STATE_MAX)
        guard current.count == previous.count, current.count.isMultiple(of: states) else { return nil }
        var user = 0.0, system = 0.0, total = 0.0
        var cores: [Double] = []
        for offset in stride(from: 0, to: current.count, by: states) {
            func ticks(_ state: Int32) -> Double {
                let i = offset + Int(state)
                return Double(current[i] &- previous[i])
            }
            let app = ticks(CPU_STATE_USER) + ticks(CPU_STATE_NICE)
            let kernel = ticks(CPU_STATE_SYSTEM)
            let all = app + kernel + ticks(CPU_STATE_IDLE)
            user += app
            system += kernel
            total += all
            cores.append(all > 0 ? (app + kernel) * 100 / all : 0)
        }
        guard total > 0 else { return nil }
        return Self(user: user * 100 / total, system: system * 100 / total, cores: cores)
    }
}

struct GraphicsLoad {
    var utilization: Double?
    var renderer: Double?
    var tiler: Double?
    var memory: Double?
}

/// Memory values use the same binary units as the Mac's installed RAM.
struct MemoryUsage {
    static let unit = 1_073_741_824.0
    let total: Double
    let apps: Double
    let wired: Double
    let compressed: Double
    let cached: Double
    var available: Double { max(0, total - apps - wired - compressed) }
}

struct ResourceProcess: Identifiable {
    let id: Int32
    let name: String
    let value: Double
}

struct ResourceDetails {
    var processCount = 0
    var cpu: [ResourceProcess]?
    var gpu: [ResourceProcess]?
    var memory: [ResourceProcess] = []
    var collecting = false
    var pressure: Int32?
    var swap: Double?
    var network: (received: Double, sent: Double)?
    var address: String?
    var uptime: TimeInterval = 0
    var version = ""
}
