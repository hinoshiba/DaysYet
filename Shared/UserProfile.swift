import Foundation
import os

enum WeekStartDay: Int, Codable, CaseIterable, Identifiable, Sendable {
    case system = 0
    // Foundation Calendar numbers weekdays from Sunday (1) to Saturday (7).
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .system: L10n.text("端末の設定に合わせる", "Use device setting")
        case .sunday: L10n.text("日曜日", "Sunday")
        case .monday: L10n.text("月曜日", "Monday")
        case .tuesday: L10n.text("火曜日", "Tuesday")
        case .wednesday: L10n.text("水曜日", "Wednesday")
        case .thursday: L10n.text("木曜日", "Thursday")
        case .friday: L10n.text("金曜日", "Friday")
        case .saturday: L10n.text("土曜日", "Saturday")
        }
    }

    func resolvedWeekday(in calendar: Calendar) -> Int {
        self == .system ? calendar.firstWeekday : rawValue
    }

    func resolvedTitle(in calendar: Calendar = .autoupdatingCurrent) -> String {
        (WeekStartDay(rawValue: resolvedWeekday(in: calendar)) ?? .sunday).title
    }
}

struct ActivitySchedule: Codable, Equatable, Sendable {
    /// Empty names use the metric's localized default label.
    var name: String
    /// Wall-clock minutes in the device's current time zone.
    var startMinute: Int
    var endMinute: Int
    /// Foundation weekday numbers; overnight activity belongs to its start day.
    var activeWeekdays: Set<Int>

    private struct ClockKey: Equatable, Sendable {
        let day: Date
        let calendar: Calendar
        let startMinute: Int
        let endMinute: Int
    }

    private struct Hours: Sendable {
        let key: ClockKey
        let interval: DateInterval
    }

    // Overnight schedules can need two consecutive dates on every refresh.
    // The cache stores only clock conversions. Weekday eligibility is always
    // checked by the caller and names never participate in time calculations.
    private let cache = OSAllocatedUnfairLock<(Hours?, Hours?)>(initialState: (nil, nil))

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name == rhs.name && lhs.startMinute == rhs.startMinute
            && lhs.endMinute == rhs.endMinute && lhs.activeWeekdays == rhs.activeWeekdays
    }

    static var daily: Self { ActivitySchedule(startMinute: 7 * 60, endMinute: 23 * 60) }
    static var work: Self { ActivitySchedule(startMinute: 9 * 60, endMinute: 18 * 60, activeWeekdays: Set(2...6)) }

    init(name: String = "", startMinute: Int, endMinute: Int, activeWeekdays: Set<Int> = Set(1...7)) {
        self.name = name
        self.startMinute = UserProfile.clampedWorkMinute(startMinute)
        self.endMinute = UserProfile.clampedWorkMinute(endMinute)
        self.activeWeekdays = activeWeekdays.intersection(1...7)
    }

    private enum CodingKeys: String, CodingKey {
        case name, startMinute, endMinute, activeWeekdays
    }

    init(from decoder: Decoder) throws {
        try self.init(from: decoder, defaults: .daily)
    }

    init(from decoder: Decoder, defaults: ActivitySchedule) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: (try? container.decode(String.self, forKey: .name)) ?? defaults.name,
            startMinute: (try? container.decode(Int.self, forKey: .startMinute)) ?? defaults.startMinute,
            endMinute: (try? container.decode(Int.self, forKey: .endMinute)) ?? defaults.endMinute,
            activeWeekdays: (try? container.decode(Set<Int>.self, forKey: .activeWeekdays)) ?? defaults.activeWeekdays
        )
    }

    var normalized: ActivitySchedule {
        ActivitySchedule(name: name, startMinute: startMinute, endMinute: endMinute, activeWeekdays: activeWeekdays)
    }

    static func fixedCalendar(_ calendar: Calendar) -> Calendar {
        // An autoupdating calendar must not change beneath a cached interval.
        var calendar = calendar == .autoupdatingCurrent ? Calendar.current : calendar
        if calendar.timeZone == .autoupdatingCurrent { calendar.timeZone = .current }
        return calendar
    }

    func interval(startingOn day: Date, calendar: Calendar) -> DateInterval {
        let startMinute = UserProfile.clampedWorkMinute(startMinute)
        let endMinute = UserProfile.clampedWorkMinute(endMinute)
        let key = ClockKey(day: day, calendar: calendar, startMinute: startMinute, endMinute: endMinute)
        let hit = cache.withLock { entries -> DateInterval? in
            if let first = entries.0, first.key == key { return first.interval }
            if let second = entries.1, second.key == key { return second.interval }
            return nil
        }
        if let hit { return hit }

        let endDay: Date
        if endMinute <= startMinute, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            endDay = calendar.startOfDay(for: next)
        } else {
            endDay = day
        }
        let start = Self.clockDate(minute: startMinute, on: day, calendar: calendar)
        let end = Self.clockDate(minute: endMinute, on: endDay, calendar: calendar)
        // A skipped clock interval during a DST change can have zero duration.
        let interval = DateInterval(start: start, end: max(end, start))
        let hours = Hours(key: key, interval: interval)
        cache.withLock { $0 = (hours, $0.0) }
        return interval
    }

    private static func clockDate(minute: Int, on day: Date, calendar: Calendar) -> Date {
        // The caller already resolved the civil day's start. Searching from
        // one second earlier includes midnight and leaves DST gaps and folds
        // to Foundation, including days on which midnight did not exist.
        let clock = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
        return calendar.nextDate(
            after: day.addingTimeInterval(-1), matching: clock,
            matchingPolicy: .nextTime, repeatedTimePolicy: .first
        ) ?? day
    }
}

struct CircleWidgetSettings: Codable, Equatable, Sendable {
    static let defaultMetrics: [MetricKind] = [.week, .month, .year, .activity]
    static let maximumCount = 8
    static let slotDefaults = defaultMetrics + MetricKind.allCases.filter { !defaultMetrics.contains($0) }

    var metrics: [MetricKind]
    var valueStyle: MetricValueStyle
    var customColors: [MetricKind: WidgetColor]

    init(
        metrics: [MetricKind] = Self.defaultMetrics,
        valueStyle: MetricValueStyle = .percentage,
        customColors: [MetricKind: WidgetColor] = [:]
    ) {
        self.metrics = metrics
        self.valueStyle = valueStyle
        self.customColors = customColors
    }

    /// Keep the chosen order and repeated selections, including lists shorter than four.
    var normalizedMetrics: [MetricKind] {
        metrics.isEmpty ? Self.defaultMetrics : Array(metrics.prefix(Self.maximumCount))
    }

    private enum CodingKeys: String, CodingKey {
        // Legacy circle-specific themes give way to the common app theme.
        case metrics, valueStyle, customColors
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedMetrics = (try? container.decode([String].self, forKey: .metrics)) ?? []
        metrics = storedMetrics.isEmpty ? Self.defaultMetrics : storedMetrics.prefix(Self.maximumCount).enumerated().map { index, value in
            MetricKind(rawValue: value) ?? Self.slotDefaults[index]
        }
        valueStyle = (try? container.decode(MetricValueStyle.self, forKey: .valueStyle)) ?? .percentage
        customColors = (try? container.decode(WidgetColorMap.self, forKey: .customColors))?.colors ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(normalizedMetrics, forKey: .metrics)
        try container.encode(valueStyle, forKey: .valueStyle)
        try container.encode(WidgetColorMap(customColors), forKey: .customColors)
    }
}

struct UserProfile: Codable, Equatable, Sendable {
    static let healthyLifeYearRange: ClosedRange<Double> = 50...110
    static let defaultHealthyLifeYears = 75.0

    private enum ProfileError: Error {
        case unsupportedDate
    }

    var birthDate: Date
    var healthyLifeYears: Double {
        didSet {
            if !Self.healthyLifeYearRange.contains(healthyLifeYears) { healthyLifeYears = oldValue }
        }
    }
    var isHealthyLifeConfigured: Bool
    var customTargetName: String
    var customTargetStartDate: Date
    var customTargetDate: Date
    var dailyActivity: ActivitySchedule
    var workActivity: ActivitySchedule
    var studySchedule: StudySchedule
    var weekStartDay: WeekStartDay
    var dashboardMetrics: [MetricKind]
    var widgetDisplayMode: WidgetDisplayMode
    var dashboardValueStyle: MetricValueStyle
    var widgetTheme: WidgetTheme
    var widgetCustomColors: [MetricKind: WidgetColor]
    var widgetLayout: WidgetLayout
    var circleWidgetSettings: CircleWidgetSettings
    var isConfigured: Bool

    var hasSupportedDates: Bool {
        ProfileDateLimits.supports(birthDate)
            && ProfileDateLimits.supports(customTargetStartDate)
            && ProfileDateLimits.supports(customTargetDate)
    }

    // Preserve existing editor and migration call sites while storing one schedule.
    var workStartMinute: Int {
        get { workActivity.startMinute }
        set { workActivity.startMinute = Self.clampedWorkMinute(newValue) }
    }

    var workEndMinute: Int {
        get { workActivity.endMinute }
        set { workActivity.endMinute = Self.clampedWorkMinute(newValue) }
    }

    func activitySchedule(for kind: MetricKind) -> ActivitySchedule {
        kind == .workday ? workActivity : dailyActivity
    }

    mutating func updateActivitySchedule(for kind: MetricKind, _ mutation: (inout ActivitySchedule) -> Void) {
        guard kind.isActivity else { return }
        var schedule = activitySchedule(for: kind)
        mutation(&schedule)
        if kind == .workday {
            workActivity = schedule.normalized
        } else {
            dailyActivity = schedule.normalized
        }
    }

    static var initial: UserProfile {
        let calendar = Calendar(identifier: .gregorian)
        let birthDate = calendar.date(from: DateComponents(year: 1990, month: 1, day: 1)) ?? .now
        let now = Date.now
        let milestoneStartDate = Calendar.autoupdatingCurrent.startOfDay(for: now)
        let customTargetDate = calendar.date(byAdding: .year, value: 3, to: now) ?? now

        return UserProfile(
            birthDate: birthDate,
            healthyLifeYears: defaultHealthyLifeYears,
            // Keep the built-in default language-neutral. The UI and snapshots
            // supply a localized fallback until the user enters a custom name.
            customTargetName: "",
            customTargetStartDate: milestoneStartDate,
            customTargetDate: customTargetDate,
            dashboardMetrics: [.week, .month, .year],
            widgetDisplayMode: .progressBars,
            dashboardValueStyle: .remaining,
            widgetTheme: .vividNight,
            isConfigured: false
        )
    }

    private enum CodingKeys: String, CodingKey {
        case birthDate
        case healthyLifeYears
        case isHealthyLifeConfigured
        case customTargetName
        case customTargetStartDate
        case customTargetDate
        case workStartMinute
        case workEndMinute
        case dailyActivity
        case workActivity
        case studySchedule
        case weekStartDay
        case dashboardMetrics
        case widgetDisplayMode
        case dashboardValueStyle
        case widgetTheme
        case widgetCustomColors
        case widgetLayout
        case circleWidgetSettings
        case isConfigured
    }

    init(
        birthDate: Date,
        healthyLifeYears: Double,
        customTargetName: String,
        customTargetStartDate: Date,
        customTargetDate: Date,
        dashboardMetrics: [MetricKind],
        widgetDisplayMode: WidgetDisplayMode,
        dashboardValueStyle: MetricValueStyle,
        widgetTheme: WidgetTheme,
        isConfigured: Bool,
        workStartMinute: Int = 9 * 60,
        workEndMinute: Int = 18 * 60,
        weekStartDay: WeekStartDay = .system,
        dailyActivity: ActivitySchedule = .daily,
        workActivity: ActivitySchedule? = nil,
        studySchedule: StudySchedule = .initial,
        circleWidgetSettings: CircleWidgetSettings = CircleWidgetSettings(),
        widgetCustomColors: [MetricKind: WidgetColor] = [:],
        widgetLayout: WidgetLayout = .rows,
        isHealthyLifeConfigured: Bool? = nil
    ) {
        self.birthDate = birthDate
        let validGoal = Self.healthyLifeYearRange.contains(healthyLifeYears)
        self.healthyLifeYears = validGoal ? healthyLifeYears : Self.defaultHealthyLifeYears
        self.isHealthyLifeConfigured = validGoal && (isHealthyLifeConfigured ?? isConfigured)
        self.customTargetName = customTargetName
        self.customTargetStartDate = customTargetStartDate
        self.customTargetDate = customTargetDate
        self.dailyActivity = dailyActivity.normalized
        self.workActivity = workActivity?.normalized ?? ActivitySchedule(
            startMinute: workStartMinute, endMinute: workEndMinute, activeWeekdays: ActivitySchedule.work.activeWeekdays
        )
        self.weekStartDay = weekStartDay
        self.studySchedule = studySchedule.normalized
        self.dashboardMetrics = dashboardMetrics
        self.widgetDisplayMode = widgetDisplayMode
        self.dashboardValueStyle = dashboardValueStyle
        self.widgetTheme = widgetTheme
        self.widgetCustomColors = widgetCustomColors
        self.widgetLayout = widgetLayout
        self.circleWidgetSettings = circleWidgetSettings
        self.isConfigured = isConfigured
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        birthDate = try container.decode(Date.self, forKey: .birthDate)
        // Keep unrelated preferences if this optional goal cannot be displayed.
        // Never pass an unbounded value to the slider or the integer age label.
        let years = try? container.decode(Double.self, forKey: .healthyLifeYears)
        let validYears = years.flatMap { Self.healthyLifeYearRange.contains($0) ? $0 : nil }
        healthyLifeYears = validYears ?? Self.defaultHealthyLifeYears
        customTargetName = try container.decode(String.self, forKey: .customTargetName)
        customTargetDate = try container.decode(Date.self, forKey: .customTargetDate)
        // Profiles from the daily-only work-hours feature must retain their
        // original clocks and enabled weekends. Only new installs default to weekdays.
        let legacyWork = ActivitySchedule(
            startMinute: (try? container.decode(Int.self, forKey: .workStartMinute)) ?? 9 * 60,
            endMinute: (try? container.decode(Int.self, forKey: .workEndMinute)) ?? 18 * 60
        )
        dailyActivity = (try? ActivitySchedule(from: container.superDecoder(forKey: .dailyActivity), defaults: .daily)) ?? .daily
        workActivity = (try? ActivitySchedule(from: container.superDecoder(forKey: .workActivity), defaults: .work)) ?? legacyWork
        studySchedule = (try? container.decode(StudySchedule.self, forKey: .studySchedule)) ?? .initial
        // Keep the existing device-calendar behavior for older profiles and
        // ignore unrecognized future values without losing other preferences.
        weekStartDay = (try? container.decode(WeekStartDay.self, forKey: .weekStartDay)) ?? .system
        // Older profiles used the birth date as the implicit milestone origin.
        // Preserve that progress when introducing an explicit start date.
        customTargetStartDate = try container.decodeIfPresent(Date.self, forKey: .customTargetStartDate) ?? birthDate
        dashboardMetrics = (try? container.decode([String].self, forKey: .dashboardMetrics))?
            .compactMap(MetricKind.init(rawValue:)) ?? [.week, .month, .year]
        widgetDisplayMode = (try? container.decode(WidgetDisplayMode.self, forKey: .widgetDisplayMode)) ?? .progressBars
        dashboardValueStyle = (try? container.decode(MetricValueStyle.self, forKey: .dashboardValueStyle)) ?? .remaining
        widgetTheme = (try? container.decode(WidgetTheme.self, forKey: .widgetTheme)) ?? .vividNight
        widgetCustomColors = (try? container.decode(WidgetColorMap.self, forKey: .widgetCustomColors))?.colors ?? [:]
        // Existing primary widgets keep their rows until changed in the app.
        widgetLayout = (try? container.decode(WidgetLayout.self, forKey: .widgetLayout)) ?? .rows
        circleWidgetSettings = (try? container.decode(CircleWidgetSettings.self, forKey: .circleWidgetSettings))
            ?? CircleWidgetSettings()
        isConfigured = try container.decode(Bool.self, forKey: .isConfigured)
        // Older onboarding always included the birth date and healthy-age goal.
        let configured = container.contains(.isHealthyLifeConfigured)
            ? (try? container.decode(Bool.self, forKey: .isHealthyLifeConfigured)) ?? false
            : isConfigured
        isHealthyLifeConfigured = configured && validYears != nil
        // Date decoding can succeed for timestamps outside the range of
        // calendar calculations and integer countdown components.
        guard hasSupportedDates else { throw ProfileError.unsupportedDate }
    }

    func encode(to encoder: Encoder) throws {
        guard hasSupportedDates else { throw ProfileError.unsupportedDate }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(birthDate, forKey: .birthDate)
        try container.encode(healthyLifeYears, forKey: .healthyLifeYears)
        try container.encode(isHealthyLifeConfigured, forKey: .isHealthyLifeConfigured)
        try container.encode(customTargetName, forKey: .customTargetName)
        try container.encode(customTargetStartDate, forKey: .customTargetStartDate)
        try container.encode(customTargetDate, forKey: .customTargetDate)
        try container.encode(dailyActivity.normalized, forKey: .dailyActivity)
        try container.encode(workActivity.normalized, forKey: .workActivity)
        try container.encode(studySchedule.normalized, forKey: .studySchedule)
        // Keep clock fields readable by an older app/extension sharing this store.
        try container.encode(workStartMinute, forKey: .workStartMinute)
        try container.encode(workEndMinute, forKey: .workEndMinute)
        try container.encode(weekStartDay, forKey: .weekStartDay)
        try container.encode(dashboardMetrics, forKey: .dashboardMetrics)
        try container.encode(widgetDisplayMode, forKey: .widgetDisplayMode)
        try container.encode(dashboardValueStyle, forKey: .dashboardValueStyle)
        try container.encode(widgetTheme, forKey: .widgetTheme)
        try container.encode(WidgetColorMap(widgetCustomColors), forKey: .widgetCustomColors)
        try container.encode(widgetLayout, forKey: .widgetLayout)
        try container.encode(circleWidgetSettings, forKey: .circleWidgetSettings)
        try container.encode(isConfigured, forKey: .isConfigured)
    }

    /// Circles inherit timeline colors, with explicit circle overrides taking precedence.
    var resolvedCircleWidgetCustomColors: [MetricKind: WidgetColor] {
        return widgetCustomColors.merging(circleWidgetSettings.customColors) { _, circle in circle }
    }

    var normalizedDashboardMetrics: [MetricKind] {
        Array(macDashboardMetrics.prefix(3))
    }

    /// macOS can show every chosen timeline; iOS keeps its three-slot layout.
    var macDashboardMetrics: [MetricKind] {
        var unique = dashboardMetrics.reduce(into: [MetricKind]()) { result, metric in
            if !result.contains(metric) { result.append(metric) }
        }
        for metric in MetricKind.allCases where unique.count < 3 && !unique.contains(metric) {
            unique.append(metric)
        }
        return unique
    }

    static func clampedWorkMinute(_ minute: Int) -> Int {
        min(max(minute, 0), 24 * 60 - 1)
    }
}

// The controls use the person's calendar for display and adding years. Their
// lower limit is a specific Gregorian day in the same local time zone.
struct ProfileDateLimits {
    let birthDates: ClosedRange<Date>
    let startDates: ClosedRange<Date>
    let latestTarget: Date

    /// Match the broad bounds used for study-day conversion. Keep older
    /// milestones valid even when they lie outside today's picker range.
    static func supports(_ date: Date) -> Bool {
        let seconds = date.timeIntervalSince1970
        return seconds.isFinite && (-64_000_000_000...253_500_000_000).contains(seconds)
    }

    init(now: Date = .now, calendar: Calendar = .current) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let first = gregorian.date(from: DateComponents(year: 1900, month: 1, day: 1)) ?? .distantPast
        let earliest = min(first, now)
        birthDates = earliest...now
        let horizon = calendar.date(byAdding: .year, value: 100, to: now) ?? .distantFuture
        latestTarget = max(horizon, now.addingTimeInterval(60))
        startDates = earliest...latestTarget.addingTimeInterval(-60)
    }

    func targetDates(after start: Date) -> ClosedRange<Date> {
        // A previously selected start can outlive a clock or calendar change.
        let minimum = start.addingTimeInterval(60)
        return minimum...max(latestTarget, minimum)
    }
}
