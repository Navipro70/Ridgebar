import Foundation

extension ResourceSummary {
    static let example = Self(
        cpu: ProcessorLoad(user: 11, system: 5, cores: [5, 10, 52, 4, 17, 7, 31, 8, 24, 21, 10, 3]),
        gpu: GraphicsLoad(utilization: 8, renderer: 7, tiler: 3, memory: 1.8),
        memory: MemoryUsage(total: 24, apps: 8.3, wired: 2.4, compressed: 0.7, cached: 5.2),
        disk: (284, 512), loadAverage: 2.31
    )
}

extension ResourceDetails {
    static let example: Self = {
        func process(_ id: Int32, _ name: String, _ value: Double) -> ResourceProcess {
            ResourceProcess(id: id, name: name, value: value)
        }
        return Self(
            processCount: 312,
            cpu: [process(1, "Safari", 9), process(2, "Blender", 5), process(3, "Finder", 2)],
            gpu: [process(2, "Blender", 50), process(1, "Safari", 20), process(3, "Finder", 10)],
            memory: [process(2, "Blender", 3.2), process(1, "Safari", 2.4), process(3, "Finder", 0.35)],
            pressure: 1, swap: 0.25, network: (1_500_000, 320_000),
            address: "192.0.2.1", uptime: 44_460, version: "26.0"
        )
    }()
}
