import Foundation

extension UserProfile {
    /// Build from defaults so a future profile field stays out of WidgetKit
    /// until a displayed metric explicitly needs it. Layout, colors, value
    /// style and metric choices have already been resolved by the provider.
    func widgetInputs(for metrics: [MetricKind]) -> UserProfile {
        var inputs = Self.widgetDefaults
        for metric in metrics {
            switch metric {
            case .month, .year:
                break
            case .week:
                inputs.weekStartDay = weekStartDay
            case .healthyLife:
                if isHealthyLifeConfigured {
                    inputs.birthDate = birthDate
                    inputs.healthyLifeYears = healthyLifeYears
                    inputs.isHealthyLifeConfigured = true
                }
            case .customLife:
                inputs.customTargetName = customTargetName
                inputs.customTargetStartDate = customTargetStartDate
                inputs.customTargetDate = customTargetDate
            case .activity:
                inputs.dailyActivity = dailyActivity
            case .workday:
                inputs.workActivity = workActivity
            case .study:
                inputs.studySchedule = studySchedule
            }
        }
        return inputs
    }

    /// A single entry can repeat a slot. All matching slots share the same
    /// instant, profile and calendar, so keep one result for this render.
    func widgetSnapshots(
        for metrics: [MetricKind], now: Date, calendar: Calendar = .autoupdatingCurrent
    ) -> [MetricSnapshot] {
        var values: [MetricSnapshot] = []
        values.reserveCapacity(metrics.count)
        for (index, metric) in metrics.enumerated() {
            if let previous = metrics[..<index].firstIndex(of: metric) {
                values.append(values[previous])
            } else {
                values.append(TimeProgressCalculator.snapshot(
                    for: metric, profile: self, now: now, calendar: calendar
                ))
            }
        }
        return values
    }

    private static let widgetDefaults = UserProfile.initial
}

/// A two-hour schedule shared by rows, circles and Lock Screen widgets.
/// Choose the first minute boundary in the user's calendar. Subsequent ticks
/// are elapsed minutes. Schedule and day boundaries still use local civil time.
struct WidgetTimelineDates {
    enum Cadence: Int, CaseIterable {
        case minute = 1
        case fiveMinutes = 5
        case fifteenMinutes = 15
    }

    let dates: [Date]
    let refreshDate: Date

    init(
        now: Date,
        calendar: Calendar,
        cadence: Cadence,
        metrics: [MetricKind],
        profile: UserProfile
    ) {
        let horizon = 120
        let end = now.addingTimeInterval(TimeInterval(horizon * 60))
        var entries = [now, end]
        entries.reserveCapacity(horizon / cadence.rawValue + metrics.count + 2)
        if cadence == .minute {
            let first = calendar.dateInterval(of: .minute, for: now)?.end ?? now.addingTimeInterval(60)
            for offset in 0..<horizon {
                entries.append(first.addingTimeInterval(TimeInterval(offset * 60)))
            }
        } else {
            for offset in stride(from: cadence.rawValue, to: horizon, by: cadence.rawValue) {
                entries.append(now.addingTimeInterval(TimeInterval(offset * 60)))
            }
        }
        // An explicit intent can repeat a metric in several positions.
        // Keep the positions, but request each set of boundaries once.
        for (index, metric) in metrics.enumerated() where !metrics[..<index].contains(metric) {
            entries.append(contentsOf: TimeProgressCalculator.transitionDates(
                for: metric, profile: profile, after: now, through: end, calendar: calendar
            ))
        }
        // Regular ticks already form a sorted run. Only the end marker and
        // transition dates may overlap a tick or arrive out of order.
        entries.sort()
        var unique = 1
        for index in 1..<entries.count where entries[index] != entries[unique - 1] {
            if unique != index { entries[unique] = entries[index] }
            unique += 1
        }
        entries.removeLast(entries.count - unique)
        dates = entries
        refreshDate = end
    }
}

/// The identifiers are shared with the WidgetKit configurations. Each
/// widget can override its metrics, so a change to any schedule or date
/// may affect every kind, regardless of the app's current selection.
enum WidgetTimelineKind: String, CaseIterable {
    case progress = "com.hinoshiba.daysyet.widget.progress"
    case circles = "com.hinoshiba.daysyet.widget.circles"
    case lockScreen = "com.hinoshiba.daysyet.widget.lock-screen"

    static func affected(from old: UserProfile, to new: UserProfile) -> Set<Self> {
        var kinds = Set<Self>()
        // Account only for settings with known, narrower consumers. Leave
        // everything else (including future fields) on the full reload path.
        var remaining = new
        if old.dashboardMetrics != new.dashboardMetrics {
            kinds.insert(.progress)
            if old.normalizedDashboardMetrics.first != new.normalizedDashboardMetrics.first {
                kinds.insert(.lockScreen)
            }
            remaining.dashboardMetrics = old.dashboardMetrics
        }
        if old.dashboardValueStyle != new.dashboardValueStyle
            || old.widgetDisplayMode != new.widgetDisplayMode || old.widgetLayout != new.widgetLayout {
            kinds.insert(.progress)
            remaining.dashboardValueStyle = old.dashboardValueStyle
            remaining.widgetDisplayMode = old.widgetDisplayMode
            remaining.widgetLayout = old.widgetLayout
        }
        if old.circleWidgetSettings != new.circleWidgetSettings {
            kinds.insert(.circles)
            // A progress widget that follows the app may display circles.
            if old.widgetLayout == .circles || new.widgetLayout == .circles {
                kinds.insert(.progress)
            }
            remaining.circleWidgetSettings = old.circleWidgetSettings
        }
        if old.widgetTheme != new.widgetTheme || old.widgetCustomColors != new.widgetCustomColors {
            kinds.formUnion([.progress, .circles])
            remaining.widgetTheme = old.widgetTheme
            remaining.widgetCustomColors = old.widgetCustomColors
        }
        return remaining == old ? kinds : Set(allCases)
    }
}
