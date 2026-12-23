import Foundation
import WidgetKit

private let widgetWrites = DispatchQueue(label: "Ridgebar.widgets", qos: .utility)

extension Dashboard {
    func publishWidgets() {
        guard !demo else { return }
        let current = resources.summary
        let snapshot = WidgetSnapshot(
            timestamp: .now, chip: resources.chip, cpu: current.cpu?.total, gpu: resources.gpu,
            memory: current.memory?.available, disk: current.disk?.available,
            limits: usage.limits.map {
                .init(name: $0.provider, period: $0.period, percent: $0.used, reset: $0.reset)
            },
            recent: history.items.prefix(3).map { $0.category.label },
            cpuProcesses: resources.details?.cpu?.prefix(3).map(\.name) ?? [])
        widgetWrites.async {
            do {
                try snapshot.write()
                WidgetCenter.shared.reloadAllTimelines()
            } catch { return }
        }
    }
}
