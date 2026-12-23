import SwiftUI

enum ResourceTab: CaseIterable {
    case cpu, gpu, memory

    var tint: Color {
        switch self {
        case .cpu: ink(0xFFCB8D)
        case .gpu: ink(0x86BCFF)
        case .memory: ink(0x74D4CD)
        }
    }

    var label: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: L("RAM free")
        }
    }
}

struct ResourceView: View {
    let store: ResourceStore
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: ResourceTab

    init(store: ResourceStore, selected: ResourceTab = .gpu, close: @escaping () -> Void) {
        self.store = store
        self.close = close
        _selected = State(initialValue: selected)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabs
            ResourceBreakdown(store: store, tab: selected)
                .frame(height: 114)
            divider
            processList
            divider
            system
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(text)
        .lineLimit(1)
        .background(base)
        .onAppear { store.detailed = true }
        .onDisappear { store.detailed = false }
    }

    private var divider: some View {
        Rectangle().fill(rule).frame(height: 0.5)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: close) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 29, height: 29)
                    .background(.white.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Back"))
            .keyboardShortcut(.cancelAction)
            Text(L("Resources")).font(.system(size: 16, weight: .semibold))
            Spacer()
            Text(store.chip).foregroundStyle(soft).truncationMode(.tail)
        }
        .frame(height: 54)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(ResourceTab.allCases, id: \.self) { tab in
                let active = tab == selected
                Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { selected = tab } } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tab.label).foregroundStyle(active ? tab.tint : soft)
                            Text(readout(tab)).font(.system(size: 18, weight: .semibold, design: .rounded))
                        }
                        .minimumScaleFactor(0.82)
                        Spacer(minLength: 0)
                        if active {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(tab.tint)
                        }
                    }
                    .padding(.horizontal, 11)
                    .frame(maxWidth: .infinity, minHeight: 55)
                    .background(active ? tab.tint.opacity(0.14) : Color.white.opacity(0.043),
                                in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func readout(_ tab: ResourceTab) -> String {
        switch tab {
        case .cpu: ResourceFormat.percent(store.summary.cpu?.total)
        case .gpu: ResourceFormat.percent(store.gpu)
        case .memory: ResourceFormat.capacity(store.summary.memory?.available)
        }
    }

    private var processes: [ResourceProcess]? {
        switch selected {
        case .cpu: store.details?.cpu
        case .gpu: store.details?.gpu
        case .memory: store.details?.memory
        }
    }

    private var processHint: String {
        switch selected {
        case .cpu: L("1 core = 100%")
        case .gpu: L("GPU time per second")
        case .memory: L("Memory footprint")
        }
    }

    private func amount(_ value: Double) -> String {
        switch selected {
        case .cpu: ResourceFormat.activity(value) + "%"
        case .gpu: ResourceFormat.activity(value) + " " + L("ms/s")
        case .memory: ResourceFormat.capacity(value)
        }
    }

    private var processList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(L("Top processes")).font(.system(size: 14, weight: .semibold))
                if let count = store.details?.processCount, count > 0, selected != .gpu {
                    Text("· \(count)").foregroundStyle(soft).help(L("Processes with readable counters"))
                }
                Spacer(minLength: 0)
                Text(processHint).foregroundStyle(soft)
            }
            .frame(height: 37)
            if let processes, let first = processes.first {
                ForEach(processes) { process in
                    HStack(spacing: 8) {
                        ProcessIcon(process: process, demo: store.demo)
                        Text(verbatim: process.name).font(.system(size: 13, weight: .medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Capsule().fill(rule)
                            .overlay(alignment: .leading) {
                                GeometryReader { area in
                                    Capsule().fill(selected.tint)
                                        .frame(width: area.size.width * process.value / max(first.value, 0.001))
                                }
                            }
                            .frame(width: 78, height: 5)
                        Text(amount(process.value)).minimumScaleFactor(0.85).frame(width: 81, alignment: .trailing)
                    }
                    .frame(maxHeight: 44)
                    .accessibilityElement(children: .combine)
                    .help(store.demo ? process.name : process.name + " · PID \(process.id)")
                }
                if processes.count < 4 { Spacer(minLength: 0) }
            } else {
                Text(emptyMessage).foregroundStyle(soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity)
    }

    private var emptyMessage: String {
        if store.details == nil || store.details?.collecting == true { return L("Collecting processes…") }
        if processes == nil || (selected == .memory && store.details?.processCount == 0) {
            return selected == .gpu ? L("GPU times unavailable") : L("Process data unavailable")
        }
        return selected == .gpu ? L("No GPU activity measured") : L("No activity measured")
    }

    private var system: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Text(L("Network"))
                Spacer(minLength: 2)
                if let network = store.details?.network {
                    Text("↓ " + ResourceFormat.transferRate(network.received))
                    Text("↑ " + ResourceFormat.transferRate(network.sent))
                } else { Text("—") }
            }
            .help(store.details?.address ?? L("No local IPv4 address"))
            HStack {
                Text(L("Disk"))
                Spacer(minLength: 2)
                if let disk = store.summary.disk {
                    Text("\(ResourceFormat.decimal(disk.available, 0)) \(L("GB")) \(L("free of")) \(ResourceFormat.decimal(disk.total, 0)) \(L("GB"))")
                    Text("· " + ResourceFormat.percent((1 - disk.available / disk.total) * 100) + " " + L("used")).foregroundStyle(soft)
                } else { Text("—") }
            }
            HStack {
                Text("macOS " + (store.details?.version ?? "—"))
                Spacer()
                Text(L("Uptime") + " " + (store.details.map { ClockLabel.duration($0.uptime) } ?? "—"))
                    .foregroundStyle(soft)
            }
        }
        .font(.system(size: 12.5, weight: .medium))
        .frame(height: 84)
        .frame(maxWidth: .infinity)
    }

}

private struct ProcessIcon: View {
    let process: ResourceProcess
    let demo: Bool
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(soft)
            }
        }
        .frame(width: 19, height: 19)
        .accessibilityHidden(true)
        .task(id: process.id) {
            guard !demo else { return }
            icon = NSRunningApplication(processIdentifier: process.id)?.icon
        }
    }

    private var symbol: String {
        guard demo else { return "app.dashed" }
        switch process.name {
        case "Blender": return "cube"
        case "Safari": return "safari"
        case "Finder": return "folder"
        default: return "app"
        }
    }
}
