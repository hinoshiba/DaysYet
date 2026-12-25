import Foundation
import os

/// A finite set of planned study days, not a record of completed sessions.
/// Civil-day keys keep a chosen date on the same date when the device travels.
struct StudySchedule: Codable, Equatable, Sendable {
    static let maximumDayCount = 366

    var name: String
    var activeWeekdays: Set<Int>
    var addedDays: Set<String>
    var excludedDays: Set<String>
    private var startDay: String
    private var endDay: String

    /// The selected dates and the inclusive end belong to the same normalized plan.
    struct ResolvedDays: Sendable {
        let dates: [Date]
        let end: Date
    }

    private struct Rules: Equatable, Sendable {
        let start, end: String
        let weekdays: Set<Int>
        let added, excluded: Set<String>
    }

    private var rules: Rules {
        Rules(start: startDay, end: endDay, weekdays: activeWeekdays, added: addedDays, excluded: excludedDays)
    }

    // Value copies can share this one entry. Neither the cache nor the plan's
    // display name participates in date resolution. No process-wide profile state.
    private struct CacheEntry: Sendable {
        let rules: Rules
        let calendar: Calendar
        let days: ResolvedDays
    }

    private var cache = OSAllocatedUnfairLock<CacheEntry?>(initialState: nil)

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name == rhs.name && lhs.rules == rhs.rules
    }

    /// DatePicker bridges use the device's current time zone. Storage uses dates
    /// on the Gregorian calendar, independent of that time zone and locale.
    var startDate: Date {
        get { startDate(in: .autoupdatingCurrent) }
        set {
            startDay = Self.dayKey(newValue, calendar: .autoupdatingCurrent)
            self = normalized
        }
    }

    /// The last day is included in the schedule.
    var endDate: Date {
        get { endDate(in: .autoupdatingCurrent) }
        set {
            endDay = Self.dayKey(newValue, calendar: .autoupdatingCurrent)
            self = normalized
        }
    }

    static var initial: StudySchedule {
        let calendar = Self.gregorianCalendar(.autoupdatingCurrent)
        let today = calendar.startOfDay(for: .now)
        return StudySchedule(
            startDate: today,
            endDate: calendar.date(byAdding: .day, value: 27, to: today) ?? today,
            // Older profiles may be read by a widget before the app is opened.
            // A date range alone must not invent a rolling study plan for them.
            activeWeekdays: []
        )
    }

    init(
        name: String = "",
        startDate: Date,
        endDate: Date,
        activeWeekdays: Set<Int> = Set(2...6),
        addedDays: Set<String> = [],
        excludedDays: Set<String> = [],
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.name = name
        self.startDay = Self.dayKey(startDate, calendar: calendar)
        self.endDay = Self.dayKey(endDate, calendar: calendar)
        self.activeWeekdays = activeWeekdays
        self.addedDays = addedDays
        self.excludedDays = excludedDays
        self = normalized
    }

    var normalized: StudySchedule {
        var result = self
        let calendar = Self.utcCalendar
        let start = Self.date(for: startDay, calendar: calendar) ?? Self.fallbackDate
        result.startDay = Self.dayKey(start, calendar: calendar)
        let proposedEnd = Self.date(for: endDay, calendar: calendar) ?? start
        let lastSupportedDate = Self.date(for: "9999-12-31", calendar: calendar)!
        let maximumEnd = min(
            calendar.date(byAdding: .day, value: Self.maximumDayCount - 1, to: start) ?? start,
            lastSupportedDate
        )
        result.endDay = Self.dayKey(min(max(proposedEnd, start), maximumEnd), calendar: calendar)
        result.activeWeekdays.formIntersection(1...7)
        let validKey: (String) -> Bool = {
            $0 >= result.startDay && $0 <= result.endDay && Self.date(for: $0, calendar: calendar) != nil
        }
        result.addedDays = Set(addedDays.filter(validKey))
        result.excludedDays = Set(excludedDays.filter(validKey))
        // A corrupt payload cannot both add and exclude one day; exclusion wins.
        result.addedDays.subtract(result.excludedDays)
        return result
    }

    struct LocalPeriod {
        let start: Date
        let end: Date
        let isEmpty: Bool
    }

    // Only the normalized civil keys determine the interval. Changing weekday
    // selections or exceptions cannot move either of its boundaries.
    func localPeriod(in calendar: Calendar) -> LocalPeriod {
        let local = Self.gregorianCalendar(calendar)
        let start = Self.boundary(startDay, step: 1, calendar: local) ?? Self.fallbackDate
        let end = Self.boundary(endDay, step: -1, calendar: local)
        // Both pickers need a representable date even if the only planned day
        // does not exist in this zone. Keep its placeholder out of all counts.
        guard let end, end >= start else { return LocalPeriod(start: start, end: start, isEmpty: true) }
        return LocalPeriod(start: start, end: end, isEmpty: false)
    }

    func startDate(in calendar: Calendar) -> Date {
        Self.boundary(startDay, step: 1, calendar: Self.gregorianCalendar(calendar)) ?? Self.fallbackDate
    }

    func endDate(in calendar: Calendar) -> Date {
        let local = Self.gregorianCalendar(calendar)
        return Self.date(for: endDay, calendar: local) ?? localPeriod(in: local).end
    }

    // A time zone may skip a whole civil date. Walk the stored Gregorian
    // calendar toward the plan's interior, leaving the original keys untouched.
    private static func boundary(_ key: String, step: Int, calendar: Calendar) -> Date? {
        if let date = date(for: key, calendar: calendar) { return date }
        let utc = utcCalendar
        guard var day = date(for: key, calendar: utc) else { return nil }
        for _ in 0..<maximumDayCount {
            guard let next = utc.date(byAdding: .day, value: step, to: day) else { return nil }
            if let found = date(for: dayKey(next, calendar: utc), calendar: calendar) { return found }
            day = next
        }
        return nil
    }

    func selectedDates(calendar: Calendar = .autoupdatingCurrent) -> [Date] {
        resolvedDays(calendar: calendar).dates
    }

    func resolvedDays(calendar: Calendar) -> ResolvedDays {
        var local = Self.gregorianCalendar(calendar)
        // Freeze an autoupdating zone so a cached entry cannot silently follow
        // a later time zone change while its dates stay in the original zone.
        if local.timeZone == .autoupdatingCurrent { local.timeZone = .current }
        let key = rules
        if let hit = cache.withLock({ $0 }), hit.rules == key, hit.calendar == local {
            return hit.days
        }

        // Compute outside the lock. A concurrent miss can only replace the
        // cache entry for a future call, never the result returned to this one.
        let schedule = normalized
        let period = schedule.localPeriod(in: local)
        let dates = period.isEmpty ? [] : schedule.collectDays(in: period, calendar: local)
        let result = ResolvedDays(dates: dates, end: period.end)
        let entry = CacheEntry(rules: key, calendar: local, days: result)
        cache.withLock { $0 = entry }
        return result
    }

    private func collectDays(in period: LocalPeriod, calendar: Calendar) -> [Date] {
        var day = period.start
        var selected: [Date] = []
        let hasExceptions = !addedDays.isEmpty || !excludedDays.isEmpty
        if !hasExceptions && activeWeekdays.isEmpty { return [] }
        // Bound iteration even for hostile decoded dates or unusual calendars.
        for _ in 0..<Self.maximumDayCount {
            guard day <= period.end else { break }
            // The loop already bounds the civil dates. Only exception lookups
            // need a formatted day key for each day in a repeating schedule.
            let isSelected = hasExceptions
                ? contains(day, calendar: calendar)
                : activeWeekdays.contains(calendar.component(.weekday, from: day))
            if isSelected { selected.append(day) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            // Midnight can be skipped by DST. Return to midnight on the next
            // ordinary day rather than carrying that day's 01:00 forward.
            let nextDay = calendar.startOfDay(for: next)
            guard nextDay > day else { break }
            day = nextDay
        }
        return selected
    }

    func isSelected(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        normalized.contains(date, calendar: Self.gregorianCalendar(calendar))
    }

    mutating func toggleDate(_ date: Date, calendar: Calendar = .autoupdatingCurrent) {
        guard ProfileDateLimits.supports(date) else { return }
        self = normalized
        let calendar = Self.gregorianCalendar(calendar)
        let key = Self.dayKey(date, calendar: calendar)
        guard key >= startDay, key <= endDay else { return }
        let selected = contains(date, calendar: calendar)
        let baseline = activeWeekdays.contains(calendar.component(.weekday, from: date))
        addedDays.remove(key)
        excludedDays.remove(key)
        if selected && baseline { excludedDays.insert(key) }
        if !selected && !baseline { addedDays.insert(key) }
    }

    static func dayKey(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        guard ProfileDateLimits.supports(date) else { return "2001-01-01" }
        let parts = gregorianCalendar(calendar).dateComponents([.era, .year, .month, .day], from: date)
        guard parts.era == 1, let year = parts.year, (1...9999).contains(year),
              let month = parts.month, let day = parts.day else { return "2001-01-01" }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private func contains(_ date: Date, calendar: Calendar) -> Bool {
        guard ProfileDateLimits.supports(date) else { return false }
        let key = Self.dayKey(date, calendar: calendar)
        guard key >= startDay, key <= endDay, !excludedDays.contains(key) else { return false }
        return addedDays.contains(key) || activeWeekdays.contains(calendar.component(.weekday, from: date))
    }

    private static func gregorianCalendar(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.firstWeekday = calendar.firstWeekday
        return gregorian
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static let fallbackDate = Date(timeIntervalSinceReferenceDate: 0)

    private static func date(for key: String, calendar: Calendar) -> Date? {
        let bytes = Array(key.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
              bytes.enumerated().allSatisfy({ $0.offset == 4 || $0.offset == 7 || (48...57).contains($0.element) })
        else { return nil }
        let pieces = key.split(separator: "-")
        guard let year = Int(pieces[0]), (1...9999).contains(year),
              let month = Int(pieces[1]), (1...12).contains(month),
              let day = Int(pieces[2]), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              dayKey(date, calendar: calendar) == key else { return nil }
        return calendar.startOfDay(for: date)
    }

    private enum CodingKeys: String, CodingKey {
        case name, startDate, endDate, activeWeekdays, addedDays, excludedDays
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.initial
        name = (try? container.decode(String.self, forKey: .name)) ?? ""
        startDay = (try? container.decode(String.self, forKey: .startDate)) ?? defaults.startDay
        endDay = (try? container.decode(String.self, forKey: .endDate)) ?? defaults.endDay
        activeWeekdays = (try? container.decode(Set<Int>.self, forKey: .activeWeekdays)) ?? defaults.activeWeekdays
        addedDays = (try? container.decode(Set<String>.self, forKey: .addedDays)) ?? []
        excludedDays = (try? container.decode(Set<String>.self, forKey: .excludedDays)) ?? []
        self = normalized
    }

    func encode(to encoder: Encoder) throws {
        let schedule = normalized
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schedule.name, forKey: .name)
        try container.encode(schedule.startDay, forKey: .startDate)
        try container.encode(schedule.endDay, forKey: .endDate)
        try container.encode(schedule.activeWeekdays, forKey: .activeWeekdays)
        try container.encode(schedule.addedDays, forKey: .addedDays)
        try container.encode(schedule.excludedDays, forKey: .excludedDays)
    }
}
