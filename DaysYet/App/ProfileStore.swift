import Foundation
import SwiftUI
#if os(iOS)
import WidgetKit
#endif

@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profile: UserProfile
    @Published private(set) var needsRecovery = false

    private let readProfile: () -> UserProfile?
    private let saveProfile: (UserProfile, UserProfile) -> Bool
    private let resetProfile: (_ onlyIfUnreadable: Bool) -> Bool

#if DEBUG
    static func usesSampleProfile(_ arguments: [String]) -> Bool {
        arguments.contains("--screenshot-mode") || arguments.contains("--screenshot-onboarding")
    }
#endif

    init(
        profile: @autoclosure @escaping () -> UserProfile? = ProfileRepository.read(),
        appliesLaunchArguments: Bool = true,
        launchArguments: [String]? = nil,
        resetProfile: @escaping (_ onlyIfUnreadable: Bool) -> Bool = { onlyIfUnreadable in
            guard ProfileRepository.reset(onlyIfUnreadable: onlyIfUnreadable) else { return false }
#if os(iOS)
            // Retired app-only editor choice predates the shared widget layout.
            UserDefaults.standard.removeObject(forKey: "widget.editor.layout")
            WidgetCenter.shared.reloadAllTimelines()
#endif
            return true
        },
        saveProfile: ((UserProfile) -> Void)? = nil
    ) {
        self.readProfile = profile
        let persist: (UserProfile, UserProfile) -> Bool = { old, updated in
            // Drafts and injected stores own persistence and never notify WidgetKit.
            if let saveProfile {
                saveProfile(updated)
                return true
            }
            guard ProfileRepository.save(updated) else { return false }
#if os(iOS)
            let affected = WidgetTimelineKind.affected(from: old, to: updated)
            if affected.count == WidgetTimelineKind.allCases.count {
                WidgetCenter.shared.reloadAllTimelines()
            } else {
                for kind in WidgetTimelineKind.allCases where affected.contains(kind) {
                    WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
                }
            }
#endif
            return true
        }
#if DEBUG
        let arguments = appliesLaunchArguments ? (launchArguments ?? ProcessInfo.processInfo.arguments) : []
        // Sample sessions must neither read nor replace a saved profile or reload real widgets.
        let usesSample = Self.usesSampleProfile(arguments)
        self.saveProfile = usesSample ? { _, _ in true } : persist
        self.resetProfile = usesSample ? { _ in true } : resetProfile
        if arguments.contains("--screenshot-onboarding") {
            var screenshotProfile = UserProfile.initial
            screenshotProfile.isConfigured = false
            self.profile = screenshotProfile
            return
        } else if arguments.contains("--screenshot-mode") {
            var screenshotProfile = UserProfile.initial
            let calendar = Calendar(identifier: .gregorian)
            screenshotProfile.birthDate = calendar.date(
                from: DateComponents(year: 1992, month: 4, day: 12)
            ) ?? screenshotProfile.birthDate
            screenshotProfile.healthyLifeYears = 82
            screenshotProfile.isHealthyLifeConfigured = true
            screenshotProfile.customTargetName = L10n.text("大切な節目", "A milestone")
            screenshotProfile.customTargetStartDate = calendar.date(
                byAdding: .year,
                value: -1,
                to: .now
            ) ?? screenshotProfile.customTargetStartDate
            screenshotProfile.customTargetDate = calendar.date(
                byAdding: .year,
                value: 5,
                to: .now
            ) ?? screenshotProfile.customTargetDate
            screenshotProfile.dashboardMetrics = [.month, .year, .customLife]
            screenshotProfile.dashboardValueStyle = arguments.contains("--screenshot-target-date")
                ? .targetDate
                : arguments.contains("--screenshot-percentage") ? .percentage : .remaining
            screenshotProfile.widgetDisplayMode = arguments.contains("--screenshot-time-and-percentage")
                ? .countdownWithPercentage
                : arguments.contains("--screenshot-countdown") ? .countdown : .progressBars
            screenshotProfile.widgetTheme = arguments.contains("--screenshot-quiet-forest")
                ? .quietForest
                : arguments.contains("--screenshot-soft-dawn")
                    ? .softDawn
                    : arguments.contains("--screenshot-calm-sea") ? .calmSea : .vividNight
            if arguments.contains("--screenshot-study-days") || arguments.contains("--screenshot-study-widget") {
                let start = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
                let end = calendar.date(byAdding: .day, value: 27, to: start) ?? start
                screenshotProfile.studySchedule = StudySchedule(
                    name: L10n.text("資格試験の準備", "Exam preparation"),
                    startDate: start, endDate: end, activeWeekdays: [2, 4, 6]
                )
                if let extra = calendar.date(byAdding: .day, value: 11, to: start) {
                    screenshotProfile.studySchedule.toggleDate(extra, calendar: calendar)
                }
                screenshotProfile.weekStartDay = .monday
                screenshotProfile.dashboardMetrics = [.study, .week, .month]
            }
            screenshotProfile.widgetLayout = arguments.contains("--screenshot-circles") ? .circles : .rows
            screenshotProfile.isConfigured = true
            self.profile = screenshotProfile
            return
        }
#else
        self.saveProfile = persist
        self.resetProfile = resetProfile
#endif
        guard var loaded = profile() else {
            self.profile = .initial
            needsRecovery = true
            return
        }
#if DEBUG
        if arguments.contains("--skip-onboarding") {
            loaded.isConfigured = true
            loaded.isHealthyLifeConfigured = true
        }
#endif
        self.profile = loaded
    }

    func retryReadingProfile() {
        guard needsRecovery, let restored = readProfile() else { return }
        profile = restored
        needsRecovery = false
    }

    func discardUnreadableProfile() {
        // The value may have become readable while the confirmation was open.
        retryReadingProfile()
        guard needsRecovery, resetProfile(true) else { return }
        profile = .initial
        needsRecovery = false
    }

    func update(_ mutation: (inout UserProfile) -> Void) {
        guard !needsRecovery else { return }
        var updated = profile
        mutation(&updated)
        guard updated.hasSupportedDates else { return }
#if os(macOS)
        updated.dashboardMetrics = updated.macDashboardMetrics
#else
        updated.dashboardMetrics = updated.normalizedDashboardMetrics
#endif
        updated.circleWidgetSettings.metrics = updated.circleWidgetSettings.normalizedMetrics
        updated.dailyActivity = updated.dailyActivity.normalized
        updated.workActivity = updated.workActivity.normalized
        updated.studySchedule = updated.studySchedule.normalized
        // The UI intentionally exposes a start date, not a hidden start time.
        updated.customTargetStartDate = Calendar.autoupdatingCurrent.startOfDay(
            for: updated.customTargetStartDate
        )
        let minimumTarget = updated.customTargetStartDate.addingTimeInterval(60)
        if updated.customTargetDate < minimumTarget {
            updated.customTargetDate = minimumTarget
        }
        // Re-selecting an existing value should not redraw views, rewrite the
        // App Group profile or request another widget timeline.
        guard updated.hasSupportedDates, updated != profile else { return }
        guard saveProfile(profile, updated) else {
            needsRecovery = true
            return
        }
        profile = updated
    }

    func setDashboardMetric(_ metric: MetricKind, at index: Int) {
#if os(macOS)
        var metrics = profile.macDashboardMetrics
#else
        var metrics = profile.normalizedDashboardMetrics
#endif
        guard metrics.indices.contains(index) else { return }
        if let duplicateIndex = metrics.firstIndex(of: metric), duplicateIndex != index {
            metrics.swapAt(index, duplicateIndex)
        } else {
            metrics[index] = metric
        }
        update { $0.dashboardMetrics = metrics }
    }

    func setCircleWidgetMetric(_ metric: MetricKind, at index: Int) {
        var metrics = profile.circleWidgetSettings.normalizedMetrics
        guard metrics.indices.contains(index) else { return }
        metrics[index] = metric
        update { $0.circleWidgetSettings.metrics = metrics }
    }

    func removeCircleWidgetMetrics(at offsets: IndexSet) {
        var metrics = profile.circleWidgetSettings.normalizedMetrics
        guard !offsets.isEmpty, offsets.allSatisfy({ metrics.indices.contains($0) }),
              offsets.count < metrics.count else { return }
        metrics.remove(atOffsets: offsets)
        update { $0.circleWidgetSettings.metrics = metrics }
    }

    func moveCircleWidgetMetrics(from offsets: IndexSet, to destination: Int) {
        var metrics = profile.circleWidgetSettings.normalizedMetrics
        guard !offsets.isEmpty, offsets.allSatisfy({ metrics.indices.contains($0) }),
              (0...metrics.count).contains(destination) else { return }
        metrics.move(fromOffsets: offsets, toOffset: destination)
        update { $0.circleWidgetSettings.metrics = metrics }
    }

    /// Widgets select existing times without changing their shared contents.
    func addCircleWidgetMetric(_ metric: MetricKind) {
        var metrics = profile.circleWidgetSettings.normalizedMetrics
        guard metrics.count < CircleWidgetSettings.maximumCount else { return }
        metrics.append(metric)
        update { $0.circleWidgetSettings.metrics = metrics }
    }

    func saveMetricSettings(_ metric: MetricKind, from draft: UserProfile) {
        update { Self.applyMetricSettings(metric, from: draft, to: &$0) }
    }

    private static func applyMetricSettings(_ metric: MetricKind, from draft: UserProfile, to profile: inout UserProfile) {
        switch metric {
        case .activity: profile.dailyActivity = draft.dailyActivity
        case .workday: profile.workActivity = draft.workActivity
        case .study: profile.studySchedule = draft.studySchedule
        case .healthyLife:
            profile.birthDate = draft.birthDate
            profile.healthyLifeYears = draft.healthyLifeYears
            profile.isHealthyLifeConfigured = true
        case .customLife:
            profile.customTargetName = draft.customTargetName
            profile.customTargetStartDate = draft.customTargetStartDate
            profile.customTargetDate = draft.customTargetDate
        case .week: profile.weekStartDay = draft.weekStartDay
        case .month, .year: break
        }
    }

#if os(macOS)
    func addMacDashboardMetric() {
        var metrics = profile.macDashboardMetrics
        guard let next = MetricKind.allCases.first(where: { !metrics.contains($0) }) else { return }
        metrics.append(next)
        update { $0.dashboardMetrics = metrics }
    }

    func removeMacDashboardMetric(at index: Int) {
        var metrics = profile.macDashboardMetrics
        guard metrics.count > 3, metrics.indices.contains(index) else { return }
        metrics.remove(at: index)
        update { $0.dashboardMetrics = metrics }
    }
#endif

    func completeOnboarding(
        birthDate: Date?,
        healthyLifeYears: Double
    ) {
        let hasGoal = birthDate != nil && UserProfile.healthyLifeYearRange.contains(healthyLifeYears)
        update {
            if let birthDate, hasGoal {
                $0.birthDate = birthDate
                $0.healthyLifeYears = healthyLifeYears
            }
            $0.isHealthyLifeConfigured = hasGoal
            $0.dashboardMetrics = hasGoal ? [.month, .year, .healthyLife] : [.week, .month, .year]
            $0.isConfigured = true
        }
    }

    func reset() {
        guard !needsRecovery else { return }
        guard resetProfile(false) else {
            needsRecovery = true
            return
        }
        profile = .initial
    }
}
