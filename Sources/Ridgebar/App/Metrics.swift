import SwiftUI

struct Metrics: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let store: ResourceStore
    let tint: Color
    var body: some View {
        HStack(spacing: 0) {
            metric("CPU", store.summary.cpu?.total, "%", store.cpuHistory, tint)
            Spacer()
            metric("GPU", store.gpu, "%", store.gpuHistory, ink(0x8DB8F2))
            Spacer()
            metric(L("RAM free"), store.summary.memory?.available, L("GB"), digits: 1)
            Spacer()
            metric(L("Disk free"), store.summary.disk?.available, L("GB"))
            Spacer().frame(width: 13)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(soft)
        }.padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            .overlay(alignment: .bottom) { rule.frame(height: 0.5).padding(.horizontal, 19) }
    }

    private func metric(
        _ key: String, _ value: Double?, _ unit: String, _ points: [Double] = [], _ color: Color = .clear,
        digits: Int = 0
    ) -> some View {
        let readout = value?.formatted(.number.precision(.fractionLength(digits))) ?? "—"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(key).font(.system(size: 11.5, weight: .medium)).foregroundStyle(soft)
                if unit == "%" {
                    Path { p in
                        for (i, y) in points.enumerated() {
                            let pt = CGPoint(
                                x: 30 * Double(i) / Double(max(1, points.count - 1)), y: 10 - min(1, y / 80) * 10)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }.stroke(color, style: .init(lineWidth: 1.35, lineCap: .round, lineJoin: .round)).frame(
                        width: 30, height: 11)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: unit == "%" ? 1 : 3) {
                Text(readout)
                    .contentTransition(.numericText(value: value ?? 0))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: readout)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                if value != nil {
                    Text(unit).font(.system(size: 12.5, weight: .medium)).foregroundStyle(text.opacity(0.88))
                }
            }
        }.lineLimit(1).minimumScaleFactor(0.76)
    }
}
