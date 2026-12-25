import AppIntents
import SwiftUI
import WidgetKit

struct DaysYetLockScreenConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "widget.lock_screen.configuration.title"
    static let description = IntentDescription("widget.lock_screen.configuration.description")

    @Parameter(title: "widget.lock_screen.configuration.metric", default: .appSelection)
    var metric: LockScreenMetricOption

    init() {
        metric = .appSelection
    }
}

struct DaysYetLockScreenTimelineEntry: TimelineEntry {
    var date: Date
    let profile: UserProfile
    let metric: MetricKind
}

struct DaysYetLockScreenTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DaysYetLockScreenTimelineEntry {
        makeEntry(date: .now, configuration: DaysYetLockScreenConfigurationIntent(), profile: .initial)
    }

    func snapshot(
        for configuration: DaysYetLockScreenConfigurationIntent,
        in context: Context
    ) async -> DaysYetLockScreenTimelineEntry {
        makeEntry(
            date: .now,
            configuration: configuration,
            profile: ProfileRepository.loadForWidget(isPreview: context.isPreview)
        )
    }

    func timeline(
        for configuration: DaysYetLockScreenConfigurationIntent,
        in context: Context
    ) async -> Timeline<DaysYetLockScreenTimelineEntry> {
        let now = Date.now
        let calendar = Calendar.autoupdatingCurrent
        let firstEntry = makeEntry(
            date: now,
            configuration: configuration,
            profile: ProfileRepository.loadForWidget(isPreview: context.isPreview)
        )
        let schedule = WidgetTimelineDates(
            now: now, calendar: calendar, cadence: .fiveMinutes,
            metrics: [firstEntry.metric], profile: firstEntry.profile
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
        configuration: DaysYetLockScreenConfigurationIntent,
        profile: UserProfile
    ) -> DaysYetLockScreenTimelineEntry {
        let metric = configuration.metric.resolved(profile: profile)
        return DaysYetLockScreenTimelineEntry(
            date: date,
            profile: profile.widgetInputs(for: [metric]),
            metric: metric
        )
    }
}

struct DaysYetLockScreenWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DaysYetLockScreenTimelineEntry

    var body: some View {
        let snapshot = TimeProgressCalculator.snapshot(
            for: entry.metric,
            profile: entry.profile,
            now: entry.date
        )
        Group {
            switch family {
            case .accessoryInline:
                inlineView(snapshot)
            case .accessoryCircular:
                circularView(snapshot)
            case .accessoryRectangular:
                rectangularView(snapshot)
            default:
                rectangularView(snapshot)
            }
        }
        .widgetMetric(snapshot)
        .containerBackground(for: .widget) {
            Color.clear
        }
    }

    private func inlineView(_ snapshot: MetricSnapshot) -> some View {
        ViewThatFits(in: .horizontal) {
            Label {
                Text("\(snapshot.valueText(style: .remaining, compact: true)) · \(snapshot.title)")
            } icon: {
                Image(systemName: snapshot.kind.symbolName)
            }
            Text(snapshot.valueText(style: .remaining, compact: true))
        }
        .lineLimit(1)
    }

    private func circularView(_ snapshot: MetricSnapshot) -> some View {
        ZStack {
            Circle()
                .stroke(.primary.opacity(0.2), lineWidth: 4)
            if snapshot.remainingFraction > 0 {
                Circle()
                    .trim(from: 1 - snapshot.remainingFraction, to: 1)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 1) {
                Image(systemName: snapshot.kind.symbolName)
                    .font(.caption2)
                Text(roundedPercentageText(for: snapshot))
                    .font(.system(.caption2, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.7)
                    .monospacedDigit()
            }
            .padding(6)
        }
        .padding(2)
        .widgetAccentable()
    }

    private func rectangularView(_ snapshot: MetricSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Label(snapshot.title, systemImage: snapshot.kind.symbolName)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                if !snapshot.isOff {
                    Text(roundedPercentageText(for: snapshot))
                        .monospacedDigit()
                }
            }
            .font(.system(.caption2, design: .rounded, weight: .semibold))

            Text(snapshot.valueText(style: .remaining, compact: true))
                .font(.system(.headline, design: .rounded, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .allowsTightening(true)
                .monospacedDigit()

            ProgressView(value: snapshot.remainingFraction)
                .progressViewStyle(.linear)
                .widgetAccentable()
                .accessibilityHidden(true)
        }
    }

    private func roundedPercentageText(for snapshot: MetricSnapshot) -> String {
        if snapshot.requiresSetup { return "—" }
        return snapshot.isOff ? "Off" : RemainingPercentage.compactText(for: snapshot.remainingFraction)
    }
}

struct DaysYetLockScreenWidget: Widget {
    let kind = WidgetTimelineKind.lockScreen.rawValue

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: DaysYetLockScreenConfigurationIntent.self,
            provider: DaysYetLockScreenTimelineProvider()
        ) { entry in
            DaysYetLockScreenWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("widget.lock_screen.gallery.title")
        .description("widget.lock_screen.gallery.description")
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
