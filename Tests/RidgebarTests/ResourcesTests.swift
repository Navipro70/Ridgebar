import Foundation
import Testing
@testable import Ridgebar

struct ResourcesTests {
    @Test func topProcessesKeepSixHighestBreakingTiesByPID() {
        var old = ActivityCounters(ticks: 100, nanoseconds: 0)
        var new = ActivityCounters(ticks: 200, nanoseconds: 1_000_000_000)
        for i in 1...400 {
            let pid = Int32.max - Int32(i)
            let load = i % 35
            old.processes[pid] = ProcessCounter(start: 10, ticks: 50, footprint: 1)
            new.processes[pid] = ProcessCounter(start: 10, ticks: 50 + UInt64(load), footprint: Double(load))
        }
        let top = new.ranked(since: old)
        let expected = [384, 349, 314, 279, 244, 209].map { Int32.max - Int32($0) }
        #expect(top.memory.map(\.id) == expected)
        #expect(top.cpu?.map(\.id) == expected)
        #expect(top.processCount == 400)
    }

    @Test func coreLoadAggregatesTicksAcrossCoresAndSurvivesCounterWrap() throws {
        func ticks(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32 = 0) -> [UInt32] {
            var values = [UInt32](repeating: 0, count: Int(CPU_STATE_MAX))
            values[Int(CPU_STATE_USER)] = user
            values[Int(CPU_STATE_SYSTEM)] = system
            values[Int(CPU_STATE_IDLE)] = idle
            values[Int(CPU_STATE_NICE)] = nice
            return values
        }
        let baseline = ticks(user: .max, system: 0, idle: 0) + ticks(user: 0, system: 0, idle: 0)
        let sample = ticks(user: 13, system: 5, idle: 80, nice: 1) + ticks(user: 0, system: 0, idle: 100)
        let load = try #require(ProcessorLoad.delta(sample, from: baseline))
        #expect(load.cores == [20, 0])
        #expect(load.user == 7.5)
        #expect(load.system == 2.5)
        #expect(load.total == 10)
        #expect(ProcessorLoad.delta(sample, from: []) == nil)
        #expect(ProcessorLoad.delta(sample, from: sample) == nil)
    }

    @Test func gpuClientNeedsAValidOwnerAndGenuineTimeCounters() throws {
        let usage: [[String: Any]] = [
            ["API": "Metal", "accumulatedGPUTime": NSNumber(value: 13)],
            ["API": "GL", "accumulatedGPUTime": UInt64(52)]
        ]
        let client = try #require(GraphicsClient.parse(creator: "pid 123, Example, GPU", usage: usage))
        #expect(client.pid == 123)
        #expect(client.name == "Example, GPU")
        #expect(client.nanoseconds == 65)
        #expect(GraphicsClient.parse(creator: "pid 1, Example", usage: [["lastSubmittedTime": 500]]) == nil)
        #expect(GraphicsClient.parse(creator: "pid 1, Example", usage: []) == nil)
        #expect(GraphicsClient.parse(creator: "Example", usage: usage) == nil)
        #expect(GraphicsClient.parse(creator: "pid 0, Example", usage: usage) == nil)
    }

    @Test func gpuRatesCombineClientsPerProcessAndIgnoreNewAndResetCounters() throws {
        func client(_ pid: Int32, _ milliseconds: UInt64) -> GraphicsClient {
            GraphicsClient(pid: pid, name: "Test", nanoseconds: milliseconds * 1_000_000)
        }
        let old = ActivityCounters(ticks: 1, nanoseconds: 0, clients: [
            1: client(21, 100), 2: client(21, 300), 3: client(23, 50), 4: client(24, 200), 5: client(25, 30)
        ])
        let new = ActivityCounters(ticks: 2, nanoseconds: 2_000_000_000, clients: [
            1: client(21, 180), 2: client(21, 340), 3: client(23, 150), 4: client(24, 3), 5: client(30, 600),
            6: client(31, 1_000)
        ])
        let rows = try #require(new.ranked(since: old).gpu)
        #expect(rows.map(\.id) == [21, 23])
        #expect(rows.map(\.value) == [60, 50])
        #expect(new.ranked(since: nil).collecting)
        var idle = new
        idle.nanoseconds += 100
        idle.ticks += 100
        #expect(idle.ranked(since: new).gpu?.isEmpty == true)
        idle.clients.removeAll()
        #expect(idle.ranked(since: new).gpu == nil)
    }

    @Test func processCPUUsesSingleCorePercentAndRejectsReusedPIDs() {
        let initial = ProcessCounter(start: 30, ticks: 110, footprint: 1)
        let old = ActivityCounters(ticks: 1000, nanoseconds: 1000, processes: [.max: initial, .max - 1: initial])
        let new = ActivityCounters(ticks: 1100, nanoseconds: 2000, processes: [
            .max: ProcessCounter(start: 30, ticks: 260, footprint: 1),
            .max - 1: ProcessCounter(start: 1090, ticks: 500, footprint: 2)
        ])
        let result = new.ranked(since: old)
        #expect(result.cpu?.map(\.value) == [150])
        #expect(result.memory.map(\.value) == [2, 1])
        #expect(result.processCount == 2)
    }

    @Test func networkUses64BitDeltasAndIgnoresReconnects() throws {
        let old = ActivityCounters(ticks: 100, nanoseconds: 0, interfaces: [
            1: .init(received: 5_000_000_000, sent: 200), 2: .init(received: 500, sent: 800)
        ])
        let new = ActivityCounters(ticks: 200, nanoseconds: 2_000_000_000, interfaces: [
            1: .init(received: 5_000_004_000, sent: 600), 2: .init(received: 0, sent: 0),
            3: .init(received: 90_000, sent: 80_000)
        ])
        let rates = try #require(new.ranked(since: old).network)
        #expect(rates.received == 2_000)
        #expect(rates.sent == 200)
        #expect(new.ranked(since: nil).network == nil)
    }

    @Test func availableMemoryAlreadyIncludesReclaimableCache() {
        let memory = MemoryUsage(total: 16, apps: 8, wired: 2, compressed: 1, cached: 3)
        #expect(memory.available == 5)
    }

    @Test @MainActor func demoStaysStaticWhenDetailsOpenAndClose() {
        let store = ResourceStore(demo: true)
        store.start()
        store.detailed = true
        #expect(store.cpu == 16)
        #expect(store.gpu == 8)
        #expect(abs(store.freeRAM - 12.6) < 0.0001)
        #expect(store.freeDisk == 284)
        #expect(store.cpuHistory.last == store.cpu)
        #expect(store.gpuHistory.last == store.gpu)
        #expect(store.details?.gpu?.first?.name == "Blender")
        store.detailed = false
        store.stop()
        #expect(store.details?.gpu?.first?.value == 50)
    }
}
