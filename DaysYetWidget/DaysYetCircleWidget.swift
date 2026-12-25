import AppIntents
import SwiftUI
import WidgetKit

struct DaysYetCircleTimelineEntry: TimelineEntry {
    var date: Date
    let profile: UserProfile
    let metrics: [MetricKind]
    let valueStyle: MetricValueStyle
    let theme: WidgetTheme
    let customColors: [MetricKind: WidgetColor]
}

struct DaysYetCircleTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DaysYetCircleTimelineEntry {
        makeEntry(date: .now, configuration: DaysYetCircleConfigurationIntent(), profile: .initial)
    }

    func snapshot(for configuration: DaysYetCircleConfigurationIntent, in context: Context) async -> DaysYetCircleTimelineEntry {
        makeEntry(date: .now, configuration: configuration)
    }

    func timeline(for configuration: DaysYetCircleConfigurationIntent, in context: Context) async -> Timeline<DaysYetCircleTimelineEntry> {
        let now = Date.now
        let calendar = Calendar.autoupdatingCurrent
        let profile = ProfileRepository.load()
        let firstEntry = makeEntry(date: now, configuration: configuration, profile: profile)
        let cadence: WidgetTimelineDates.Cadence = firstEntry.valueStyle == .remaining
            ? .minute : .fiveMinutes
        let schedule = WidgetTimelineDates(
            now: now, calendar: calendar, cadence: cadence,
            metrics: firstEntry.metrics, profile: profile
        )
        let entries = schedule.dates.map { date in
            var entry = firstEntry
            entry.date = date
            return entry
        }
        return Timeline(entries: entries, policy: .after(schedule.refreshDate))
    }

    private func makeEntry(
        date: Date,
        configuration: DaysYetCircleConfigurationIntent,
        profile: UserProfile = ProfileRepository.load()
    ) -> DaysYetCircleTimelineEntry {
        let metrics = configuration.resolvedMetrics(profile: profile)
        return DaysYetCircleTimelineEntry(
            date: date,
            profile: profile.widgetInputs(for: metrics),
            metrics: metrics,
            valueStyle: configuration.resolvedValueStyle(profile: profile),
            theme: configuration.resolvedTheme(profile: profile),
            customColors: configuration.resolvedCustomColors(profile: profile).filter { metrics.contains($0.key) }
        )
    }
}

struct DaysYetCircleWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DaysYetCircleTimelineEntry

    var body: some View {
        CircleWidgetGrid(
            snapshots: entry.metrics.map {
                TimeProgressCalculator.snapshot(for: $0, profile: entry.profile, now: entry.date)
            },
            valueStyle: entry.valueStyle,
            theme: entry.theme,
            size: CircleWidgetSize(family: family),
            customColors: entry.customColors
        )
        .containerBackground(for: .widget) {
            WidgetThemeBackground(theme: entry.theme)
        }
    }
}

struct DaysYetCircleWidget: Widget {
    let kind = "com.hinoshiba.daysyet.widget.circles"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: DaysYetCircleConfigurationIntent.self,
            provider: DaysYetCircleTimelineProvider()
        ) { entry in
            DaysYetCircleWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("widget.circle.gallery.title")
        .description("widget.circle.gallery.description")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
