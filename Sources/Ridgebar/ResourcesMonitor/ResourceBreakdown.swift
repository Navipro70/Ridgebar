import SwiftUI

struct ResourceBreakdown: View {
    let store: ResourceStore
    let tab: ResourceTab

    var body: some View {
        VStack(spacing: 10) {
            switch tab {
            case .cpu: cpu
            case .gpu: gpu
            case .memory: memory
            }
        }
        .font(.system(size: 12, weight: .medium))
    }

    @ViewBuilder private var cpu: some View {
        HStack(spacing: 18) {
            history(store.cpuHistory)
            if let cores = store.summary.cpu?.cores {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(cores.indices, id: \.self) { i in
                        let label = L("Core") + " \(i + 1) · " + ResourceFormat.percent(cores[i])
                        Capsule().fill(rule)
                            .overlay(alignment: .bottom) {
                                Capsule().fill(tab.tint)
                                    .frame(height: 48 * cores[i] / 100)
                            }
                            .help(label)
                            .accessibilityLabel(label)
                    }
                }
                .frame(width: 142, height: 48)
            }
        }
        HStack {
            fact(L("User"), ResourceFormat.percent(store.summary.cpu?.user))
            fact(L("System"), ResourceFormat.percent(store.summary.cpu?.system))
            fact(L("Load · 1 min"), store.summary.loadAverage.map { ResourceFormat.decimal($0, 2) } ?? "—")
        }
    }

    @ViewBuilder private var gpu: some View {
        let gpu = store.summary.gpu
        history(store.gpuHistory)
        HStack {
            fact(L("Renderer"), ResourceFormat.percent(gpu.renderer))
            fact(L("Tiler"), ResourceFormat.percent(gpu.tiler))
            fact(L("GPU memory"), ResourceFormat.capacity(gpu.memory))
        }
    }

    @ViewBuilder private var memory: some View {
        if let memory = store.summary.memory {
            let parts = [(L("Apps"), memory.apps, tab.tint), (L("Wired"), memory.wired, ResourceTab.gpu.tint),
                         (L("Compressed"), memory.compressed, ResourceTab.cpu.tint),
                         (L("Cache"), memory.cached, soft)]
            GeometryReader { area in
                HStack(spacing: 0) {
                    ForEach(parts, id: \.0) { part in
                        part.2.frame(width: area.size.width * part.1 / memory.total)
                    }
                }
            }
            .frame(height: 8)
            .background(rule)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            HStack(spacing: 4) {
                ForEach(parts, id: \.0) { part in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle().fill(part.2).frame(width: 6, height: 6)
                            Text(part.0).foregroundStyle(soft)
                        }
                        Text(ResourceFormat.capacity(part.1))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                fact(L("Total"), ResourceFormat.capacity(memory.total))
                fact(L("Pressure"), pressure)
                fact(L("Swap"), ResourceFormat.capacity(store.details?.swap))
            }
        } else {
            Text(L("Memory data unavailable")).foregroundStyle(soft)
        }
    }

    private var pressure: String {
        switch store.details?.pressure {
        case 1: L("Low")
        case 2: L("Moderate")
        case 4: L("High")
        default: "—"
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(soft)
            Text(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .minimumScaleFactor(0.9)
    }

    private func history(_ values: [Double]) -> some View {
        Canvas { context, size in
            for y in [0.0, 0.5, 1.0] {
                var guide = Path()
                guide.move(to: CGPoint(x: 0, y: y * size.height))
                guide.addLine(to: CGPoint(x: size.width, y: y * size.height))
                context.stroke(guide, with: .color(rule), style: StrokeStyle(lineWidth: 0.7, dash: [2, 4]))
            }
            guard values.count > 1 else { return }
            var line = Path()
            let step = size.width / Double(values.count - 1)
            for (i, value) in values.enumerated() {
                let point = CGPoint(x: Double(i) * step, y: size.height * (1 - value / 100))
                if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [tab.tint.opacity(0.4), tab.tint.opacity(0.04)]),
                                                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(tab.tint), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 48)
        .accessibilityLabel(tab.label + " · " + L("Load history"))
        .overlay {
            if values.isEmpty { Text(L("No samples")).foregroundStyle(soft) }
        }
    }
}

enum ResourceFormat {
    static func decimal(_ value: Double, _ digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func percent(_ value: Double?) -> String {
        value.map { decimal($0, 0) + "%" } ?? "—"
    }

    static func activity(_ value: Double) -> String {
        value > 0 && value < 0.1 ? "<" + decimal(0.1) : decimal(value)
    }

    static func capacity(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value > 0 && value < 1 {
            let megabytes = value * 1024
            return (megabytes < 1 ? "<1" : decimal(megabytes, 0)) + " " + L("MB")
        }
        return decimal(value, value >= 100 || value == 0 ? 0 : 1) + " " + L("GB")
    }

    static func transferRate(_ rate: Double) -> String {
        if rate >= 1e9 { return decimal(rate / 1e9) + " " + L("GB/s") }
        if rate >= 1e6 { return decimal(rate / 1e6) + " " + L("MB/s") }
        if rate >= 1000 { return decimal(rate / 1000) + " " + L("KB/s") }
        return decimal(rate, 0) + " " + L("B/s")
    }
}
