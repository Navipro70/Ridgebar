import SwiftUI
import WidgetKit

struct SummaryEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct SummaryProvider: TimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { SummaryEntry(date: .now, snapshot: nil) }

    private func read() -> SummaryEntry {
        let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: Data(contentsOf: WidgetSnapshot.file))
        return SummaryEntry(date: .now, snapshot: snapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) { completion(read()) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) {
        let first = read()
        let entries = (0..<15).map { SummaryEntry(date:first.date + Double($0 * 60),snapshot:first.snapshot) }
        completion(Timeline(entries: entries, policy: .after(first.date.addingTimeInterval(900))))
    }
}

protocol SummaryWidget: Widget {
    var kind: String { get }
    var title: String { get }
    var description: String { get }
}

extension SummaryWidget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SummaryProvider()) { entry in
            SummaryContent(entry: entry, title: title, kind: kind)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [ink(0x252A3C), base], startPoint: .top, endPoint: .bottom)
                }
                .widgetURL(URL(string: "ridgebar://" + kind))
        }
        .configurationDisplayName(title).description(description)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SummaryContent: View {
    let entry: SummaryEntry
    let title: String
    let kind: String
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "mountain.2.fill").foregroundStyle(ink(0xFFCA91))
                Text(title).bold()
                Spacer()
                if family != .systemSmall, let date = entry.snapshot?.timestamp {
                    Text(date, style: .relative).font(.caption2).foregroundStyle(soft)
                }
            }
            if let data = entry.snapshot {
                if kind != "limits" {
                    HStack {
                        stat("CPU", data.cpu, "%")
                        Spacer()
                        stat("GPU", data.gpu, "%")
                    }
                    HStack {
                        stat(L("RAM free"), data.memory, L("GB"))
                        Spacer()
                        stat(L("Disk free"), data.disk, L("GB"))
                    }
                    if family != .systemSmall {
                        Divider()
                        if kind == "resources" {
                            Text(data.chip).foregroundStyle(soft)
                            if !data.cpuProcesses.isEmpty { Text(data.cpuProcesses.joined(separator: " · ")) }
                        } else {
                            Link(
                                data.recent.isEmpty ? L("Recents") : data.recent.joined(separator: " · "),
                                destination: URL(string: "ridgebar://history")!)
                        }
                    }
                }
                if kind == "limits" || family == .systemLarge {
                    if family == .systemLarge { Divider() }
                    let quotas = data.limits.filter { ($0.reset ?? .distantFuture) > entry.date }
                    if quotas.isEmpty { Text(L("Connect")).foregroundStyle(soft) }
                    ForEach(quotas.indices, id: \.self) { i in
                        let limit = quotas[i]
                        HStack(spacing: 4) {
                            Text(limit.name)
                            Text(L(limit.period)).foregroundStyle(soft)
                            Spacer()
                            if let percent = limit.percent { Text("\(Int(percent.rounded()))%").bold() }
                            if family != .systemSmall, let date = limit.reset {
                                Text(ClockLabel.reset(date,now:entry.date,countdown:true)).foregroundStyle(soft)
                            }
                        }.font(.caption)
                    }
                }
                Spacer(minLength: 0)
                if family == .systemSmall {
                    Text(data.timestamp, style: .relative).font(.caption2).foregroundStyle(soft)
                }
            } else {
                Spacer()
                Text(L("Open Ridgebar")).foregroundStyle(soft)
                Spacer()
            }
        }.font(.system(size: 12)).foregroundStyle(text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }

    func stat(_ label: String, _ value: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(soft)
            Text(value.map { "\(Int($0.rounded()))\(unit)" } ?? "—").bold()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct OverviewWidget: SummaryWidget {
    let kind = "home", title = "Ridgebar", description = L("System overview and recents")
}
struct ResourceWidget: SummaryWidget {
    let kind = "resources", title = L("Resources"), description = L("CPU, GPU, memory and storage")
}
struct LimitsWidget: SummaryWidget {
    let kind = "limits", title = L("AI usage"), description = L("Subscription limits and resets")
}

@main struct RidgebarWidgets: WidgetBundle {
    var body: some Widget {
        OverviewWidget()
        ResourceWidget()
        LimitsWidget()
    }
}
