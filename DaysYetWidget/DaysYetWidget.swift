import AppIntents
import SwiftUI
import WidgetKit

struct DaysYetTimelineEntry: TimelineEntry {
    var date: Date
    let profile: UserProfile
    let layout: WidgetLayout
    let metrics: [MetricKind]
    let displayMode: WidgetDisplayMode
    let valueStyle: MetricValueStyle
    let theme: WidgetTheme
    let customColors: [MetricKind: WidgetColor]
}

struct DaysYetTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DaysYetTimelineEntry {
        let profile = UserProfile.initial
        return DaysYetTimelineEntry(
            date: .now,
            profile: profile,
            layout: .rows,
            metrics: [.week, .month, .year],
            displayMode: .progressBars,
            valueStyle: .remaining,
            theme: .vividNight,
            customColors: [:]
        )
    }

    func snapshot(for configuration: DaysYetConfigurationIntent, in context: Context) async -> DaysYetTimelineEntry {
        makeEntry(
            date: .now,
            configuration: configuration,
            family: context.family,
            profile: ProfileRepository.loadForWidget(isPreview: context.isPreview)
        )
    }

    func timeline(for configuration: DaysYetConfigurationIntent, in context: Context) async -> Timeline<DaysYetTimelineEntry> {
        let now = Date.now
        let calendar = Calendar.autoupdatingCurrent
        let firstEntry = makeEntry(
            date: now,
            configuration: configuration,
            family: context.family,
            profile: ProfileRepository.loadForWidget(isPreview: context.isPreview)
        )
        let needsMinuteUpdates = firstEntry.valueStyle == .remaining
            || (firstEntry.layout == .rows && firstEntry.displayMode.showsLiveCountdown)
        let cadence: WidgetTimelineDates.Cadence = needsMinuteUpdates
            ? .minute : (firstEntry.layout == .circles ? .fiveMinutes : .fifteenMinutes)
        let schedule = WidgetTimelineDates(
            now: now, calendar: calendar, cadence: cadence,
            metrics: firstEntry.metrics, profile: firstEntry.profile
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
        configuration: DaysYetConfigurationIntent,
        family: WidgetFamily,
        profile: UserProfile
    ) -> DaysYetTimelineEntry {
        let layout = configuration.resolvedLayout(profile: profile)
        let resolved = configuration.resolvedMetrics(profile: profile)
        let metrics = layout == .circles
            ? CircleWidgetSize(family: family).visibleMetrics(resolved) : resolved
        return DaysYetTimelineEntry(
            date: date,
            profile: profile.widgetInputs(for: metrics),
            layout: layout,
            metrics: metrics,
            displayMode: configuration.displayMode.resolved(profileMode: profile.widgetDisplayMode),
            valueStyle: configuration.resolvedValueStyle(profile: profile),
            theme: configuration.resolvedTheme(profile: profile),
            customColors: configuration.resolvedCustomColors(profile: profile).filter { metrics.contains($0.key) }
        )
    }
}

struct DaysYetWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    let entry: DaysYetTimelineEntry

    private var palette: WidgetThemePalette { entry.theme.palette }

    var body: some View {
        Group {
            if entry.layout == .circles {
                CircleWidgetGrid(
                    snapshots: entry.profile.widgetSnapshots(for: entry.metrics, now: entry.date),
                    valueStyle: entry.valueStyle,
                    theme: entry.theme,
                    size: CircleWidgetSize(family: family),
                    customColors: entry.customColors
                )
            } else {
                rows
            }
        }
        .foregroundStyle(renderingMode == .fullColor && showsContainerBackground ? AnyShapeStyle(palette.foreground) : AnyShapeStyle(Color.primary))
        .containerBackground(for: .widget) {
            WidgetThemeBackground(theme: entry.theme)
        }
    }

    private var rows: some View {
        let snapshots = entry.profile.widgetSnapshots(for: entry.metrics, now: entry.date)
        return VStack(spacing: 0) {
            ForEach(Array(snapshots.prefix(3).enumerated()), id: \.offset) { _, snapshot in
                WidgetMetricRow(
                    snapshot: snapshot,
                    mode: entry.displayMode,
                    valueStyle: entry.valueStyle,
                    theme: entry.theme,
                    compact: family == .systemSmall,
                    customColors: entry.customColors
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }
}

private struct WidgetMetricRow: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    @ScaledMetric(relativeTo: .caption2) private var tightCaptionSize: CGFloat = 10
    let snapshot: MetricSnapshot
    let mode: WidgetDisplayMode
    let valueStyle: MetricValueStyle
    let theme: WidgetTheme
    let compact: Bool
    let customColors: [MetricKind: WidgetColor]

    private var palette: WidgetThemePalette { theme.palette }
    private var usesThemeForeground: Bool { renderingMode == .fullColor && showsContainerBackground }

    var body: some View {
        Group {
            switch mode {
            case .countdown:
                countdown
            case .countdownWithPercentage:
                countdownWithPercentage
            case .progressBars:
                progressBar
            }
        }
        .widgetMetric(snapshot)
    }

    @ViewBuilder
    private var countdownWithPercentage: some View {
        if compact {
            ViewThatFits(in: .vertical) {
                compactCountdownWithPercentage(condensed: false, tight: false, barHeight: 3)
                compactCountdownWithPercentage(condensed: true, tight: false, barHeight: 2)
                compactCountdownWithPercentage(condensed: true, tight: true, barHeight: 2)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 0) {
                        countdownTitle()
                        percentageBadge()
                    }
                    Spacer(minLength: 4)
                    CountdownValueLabel(snapshot: snapshot, compact: false, combined: true)
                }
                metricProgressBar(height: 3)
            }
        }
    }

    @ViewBuilder
    private var countdown: some View {
        if compact {
            ViewThatFits(in: .vertical) {
                compactCountdown(condensed: false)
                compactCountdown(condensed: true)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                countdownTitle()
                Spacer(minLength: 4)
                countdownValue
            }
        }
    }

    private func countdownTitle(tight: Bool = false) -> some View {
        Text(snapshot.title)
            .font(
                tight
                    ? .system(size: tightCaptionSize, weight: .semibold, design: .rounded)
                    : .system(compact ? .caption2 : .caption, design: .rounded, weight: .semibold)
            )
            .foregroundStyle(
                usesThemeForeground
                    ? AnyShapeStyle(palette.secondaryForeground)
                    : AnyShapeStyle(HierarchicalShapeStyle.secondary)
            )
            .lineLimit(1)
            .minimumScaleFactor(0.72)
    }

    private var countdownValue: some View {
        CountdownValueLabel(snapshot: snapshot, compact: compact)
    }

    private func compactCountdown(condensed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            countdownTitle()
            CountdownValueLabel(snapshot: snapshot, compact: true, condensed: condensed)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func compactCountdownWithPercentage(
        condensed: Bool,
        tight: Bool,
        barHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                countdownTitle(tight: tight)
                Spacer(minLength: 2)
                percentageBadge(tight: tight)
            }
            CountdownValueLabel(snapshot: snapshot, compact: true, condensed: condensed, tight: tight)
            metricProgressBar(height: barHeight)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func percentageBadge(tight: Bool = false) -> some View {
        if !snapshot.isOff {
            Text(snapshot.percentageText)
                .font(
                    tight
                        ? .system(size: tightCaptionSize, weight: .bold, design: .rounded)
                        : .system(compact ? .caption2 : .caption, design: .rounded, weight: .bold)
                )
                .monospacedDigit()
                .foregroundStyle(
                    usesThemeForeground
                        ? AnyShapeStyle(palette.foreground)
                        : AnyShapeStyle(Color.primary)
                )
                .padding(.horizontal, tight ? 4 : (compact ? 5 : 7))
                .padding(.vertical, compact ? 0 : 2)
                .background(badgeBackground, in: Capsule())
        }
    }

    private var badgeBackground: AnyShapeStyle {
        if usesThemeForeground {
            return AnyShapeStyle(palette.accent.opacity(0.18))
        }
        return AnyShapeStyle(Color.primary.opacity(0.14))
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(snapshot.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Spacer(minLength: 4)
                Text(snapshot.valueText(style: valueStyle, compact: compact))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            .font(.system(.caption, design: .rounded, weight: .semibold))

            metricProgressBar(height: compact ? 4 : 6)
        }
    }

    private func metricProgressBar(height: CGFloat) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width * snapshot.remainingFraction
            ZStack(alignment: .leading) {
                Capsule().fill(trackStyle)
                if width > 0 {
                    Capsule()
                        .fill(barStyle)
                        .frame(width: width)
                        .widgetAccentable()
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private var trackStyle: AnyShapeStyle {
        if usesThemeForeground {
            return AnyShapeStyle(palette.track)
        }
        return AnyShapeStyle(Color.primary.opacity(0.14))
    }

    private var barStyle: AnyShapeStyle {
        if renderingMode == .fullColor {
            return AnyShapeStyle(
                LinearGradient(
                    colors: palette.colors(for: snapshot.kind, customColors: customColors),
                    startPoint: .leading, endPoint: .trailing
                )
            )
        }
        return AnyShapeStyle(Color.primary)
    }
}

struct DaysYetWidget: Widget {
    let kind = WidgetTimelineKind.progress.rawValue

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: DaysYetConfigurationIntent.self,
            provider: DaysYetTimelineProvider()
        ) { entry in
            DaysYetWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("widget.gallery.title")
        .description("widget.gallery.description")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
