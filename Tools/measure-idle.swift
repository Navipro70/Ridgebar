// Run with "swift Tools/measure-idle.swift [seconds]" on a logged-in Mac.
import AppKit

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count <= 2, let duration = Int(args.dropFirst().first ?? "30"), (1...3600).contains(duration) else {
    fail("Expected a duration of 1–3600 seconds.")
}
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.navipro70.Ridgebar")
guard apps.count == 1, let app = apps.first, app.isFinishedLaunching else {
    fail("Run exactly one release copy of Ridgebar and wait for startup to finish.")
}

func sample(_ pid: pid_t) -> rusage_info_v0 {
    // Read geometry only. No screen pixels or window titles are needed.
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [[String: Any]] else {
        fail("Could not check panel visibility.")
    }
    for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid {
        guard let bounds = window[kCGWindowBounds as String] as? [String: NSNumber],
              let height = bounds["Height"] else { fail("Missing window bounds.") }
        if height.doubleValue >= 538 { fail("Hide the dashboard and repeat the measurement.") }
    }
    var usage = rusage_info_v0()
    let status = withUnsafeMutablePointer(to: &usage) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
        }
    }
    guard status == 0 else { fail("Ridgebar exited or its counters are unavailable.") }
    return usage
}

let pid = app.processIdentifier
let initial = sample(pid)
let start = mach_absolute_time()
let uptime = ProcessInfo.processInfo.systemUptime
var last = initial
var totalMB = 0.0
for _ in 0..<duration {
    Thread.sleep(forTimeInterval: 1)
    last = sample(pid)
    guard last.ri_proc_start_abstime == initial.ri_proc_start_abstime else { fail("Ridgebar restarted.") }
    totalMB += Double(last.ri_phys_footprint) / 1e6
}
let elapsed = mach_absolute_time() - start
let ticks = (last.ri_user_time - initial.ri_user_time) + (last.ri_system_time - initial.ri_system_time)
let report = [
    "seconds": ProcessInfo.processInfo.systemUptime - uptime,
    "cpuPercentOfOneCore": 100 * Double(ticks) / Double(elapsed),
    "averageFootprintMB": totalMB / Double(duration),
]
print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
