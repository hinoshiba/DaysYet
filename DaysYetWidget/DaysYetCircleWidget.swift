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
        let refreshDate = calendar.date(byAdding: .hour, value: 2, to: now)
            ?? now.addingTimeInterval(7_200)
        var entryDates = [now, refreshDate]

        if firstEntry.valueStyle == .remaining {
            let nextMinute = calendar.dateInterval(of: .minute, for: now)?.end
                ?? now.addingTimeInterval(60)
            entryDates += (0..<120).compactMap {
                calendar.date(byAdding: .minute, value: $0, to: nextMinute)
            }
        } else {
            entryDates += (1..<24).compactMap {
                calendar.date(byAdding: .minute, value: $0 * 5, to: now)
            }
        }

        // Include scheduled transitions for every configured circle.
        for metric in firstEntry.metrics {
            entryDates += TimeProgressCalculator.transitionDates(
                for: metric, profile: profile, after: now, through: refreshDate, calendar: calendar
            )
        }

        let entries = Set(entryDates).sorted().map { date in
            var entry = firstEntry
            entry.date = date
            return entry
        }
        return Timeline(entries: entries, policy: .after(refreshDate))
    }

    private func makeEntry(
        date: Date,
        configuration: DaysYetCircleConfigurationIntent,
        profile: UserProfile = ProfileRepository.load()
    ) -> DaysYetCircleTimelineEntry {
        DaysYetCircleTimelineEntry(
            date: date,
            profile: profile,
            metrics: configuration.resolvedMetrics(profile: profile),
            valueStyle: configuration.resolvedValueStyle(profile: profile),
            theme: configuration.resolvedTheme(profile: profile),
            customColors: configuration.resolvedCustomColors(profile: profile)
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
