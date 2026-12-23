import Foundation

enum Landscape: Int {
    case sunset, night, aurora, daylight

    init(hour: Int) {
        switch hour {
        case 6..<10, 17..<20: self = .sunset
        case 10..<17: self = .daylight
        case 20..<23: self = .aurora
        default: self = .night
        }
    }

    static var current: Landscape { Landscape(hour: Calendar.current.component(.hour, from: Date())) }
}

enum ClockLabel {
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        if minutes >= 1440 { return L("%dd %dh", minutes / 1440, minutes / 60 % 24) }
        if minutes >= 60 { return L("%dh %02dm", minutes / 60, minutes % 60) }
        return L("%dm", minutes)
    }

    static func reset(_ date: Date?, now: Date, countdown: Bool) -> String {
        guard let date else { return "—" }
        guard date > now else { return L("Due") }
        if countdown { return date.timeIntervalSince(now) < 60 ? L("<1m") : duration(date.timeIntervalSince(now)) }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: date)
        let time = String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0)
        if Calendar.current.isDate(date, inSameDayAs: now) { return time }
        return date.formatted(.dateTime.weekday(.abbreviated)) + " " + time
    }
}
