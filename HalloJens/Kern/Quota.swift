import Foundation

enum ModelPreference: String, Codable, CaseIterable, Identifiable {
    case automatic
    case duplexOnly
    case live1Only

    var id: String { rawValue }

    var models: [LiveModel] {
        switch self {
        case .automatic: return [.duplex, .live1]
        case .duplexOnly: return [.duplex]
        case .live1Only: return [.live1]
        }
    }
}

/// Zählt die Gespräche pro Tag. Google setzt das Kontingent um Mitternacht kalifornischer Zeit zurück.
struct QuotaBook: Codable, Equatable {
    private(set) var day: String = ""
    private(set) var used: [String: Int] = [:]
    private(set) var blocked: [String] = []

    static var pacific: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    static func dayKey(_ date: Date) -> String {
        let parts = pacific.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year!)-\(parts.month!)-\(parts.day!)"
    }

    static func nextReset(after date: Date) -> Date {
        let start = pacific.startOfDay(for: date)
        return pacific.date(byAdding: .day, value: 1, to: start)!
    }

    private mutating func rollOver(_ now: Date) {
        let key = Self.dayKey(now)
        if key != day {
            day = key
            used = [:]
            blocked = []
        }
    }

    func remaining(_ model: LiveModel, now: Date) -> Int {
        guard Self.dayKey(now) == day else { return model.freeCallsPerDay }
        if blocked.contains(model.rawValue) { return 0 }
        return max(0, model.freeCallsPerDay - (used[model.rawValue] ?? 0))
    }

    func remaining(_ preference: ModelPreference, now: Date) -> Int {
        preference.models.reduce(0) { $0 + remaining($1, now: now) }
    }

    func pick(_ preference: ModelPreference, excluding tried: Set<LiveModel> = [], now: Date) -> LiveModel? {
        preference.models.first { !tried.contains($0) && remaining($0, now: now) > 0 }
    }

    mutating func recordCall(_ model: LiveModel, now: Date) {
        rollOver(now)
        used[model.rawValue, default: 0] += 1
    }

    /// Google selbst hat „Tageslimit erreicht“ gemeldet.
    mutating func block(_ model: LiveModel, now: Date) {
        rollOver(now)
        if !blocked.contains(model.rawValue) { blocked.append(model.rawValue) }
    }
}
