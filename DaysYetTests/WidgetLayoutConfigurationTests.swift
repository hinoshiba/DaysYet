import SwiftUI
import XCTest
#if os(macOS)
@testable import DaysYetMac
#else
@testable import DaysYet
#endif

final class WidgetLayoutConfigurationTests: XCTestCase {
    func testGalleryPreviewNeverReadsTheSharedProfile() {
        var profile = UserProfile.initial
        profile.isConfigured = true
        profile.customTargetName = "Private milestone"
        var reads = 0
        func readProfile() -> UserProfile? {
            reads += 1
            return profile
        }

        let preview = ProfileRepository.loadForWidget(isPreview: true, readProfile: readProfile)
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(preview.isConfigured)
        XCTAssertTrue(preview.customTargetName.isEmpty)
        let live = ProfileRepository.loadForWidget(isPreview: false, readProfile: readProfile)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(live, profile)
        let unavailable = ProfileRepository.loadForWidget(isPreview: false) { nil }
        XCTAssertFalse(unavailable.isConfigured)
        XCTAssertTrue(unavailable.customTargetName.isEmpty)
    }

    func testSmallCircleTimelineExcludesHiddenSchedulesAndRepeatedSlotTransitions() {
        var profile = UserProfile.initial
        profile.workActivity.name = "Private work"
        profile.studySchedule.name = "Private study"
        profile.customTargetName = "Private milestone"
        profile.isHealthyLifeConfigured = true
        let metrics: [MetricKind] = [
            .week, .week, .year, .month, .customLife, .workday, .study, .healthyLife
        ]
        XCTAssertEqual(CircleWidgetSize.medium.visibleMetrics(metrics), metrics)
        XCTAssertEqual(CircleWidgetSize.large.visibleMetrics(metrics), metrics)
        let visible = CircleWidgetSize.small.visibleMetrics(metrics)
        XCTAssertEqual(visible, [.week, .week, .year, .month])
        let inputs = profile.widgetInputs(for: visible)
        XCTAssertTrue(inputs.customTargetName.isEmpty)
        XCTAssertFalse(inputs.isHealthyLifeConfigured)
        XCTAssertTrue(inputs.workActivity.name.isEmpty)
        XCTAssertTrue(inputs.studySchedule.name.isEmpty)

        let now = Date(timeIntervalSince1970: 1_772_951_819.125)
        let target = now.addingTimeInterval(457.5)
        profile.customTargetStartDate = now.addingTimeInterval(-86_400)
        profile.customTargetDate = target
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for cadence in WidgetTimelineDates.Cadence.allCases {
            func dates(_ selection: [MetricKind]) -> [Date] {
                WidgetTimelineDates(
                    now: now, calendar: calendar, cadence: cadence,
                    metrics: selection, profile: profile.widgetInputs(for: selection)
                ).dates
            }
            XCTAssertTrue(dates(metrics).contains(target))
            XCTAssertFalse(dates(visible).contains(target))
            XCTAssertEqual(dates(visible), dates([.week, .year, .month]))
            XCTAssertEqual(dates([.customLife, .customLife]), dates([.customLife]))
        }
    }

    func testRepeatedMetricsKeepTheirPositionsAndRefreshAtTheNextInstant() {
        let metrics: [MetricKind] = [.study, .workday, .week, .study, .week, .month, .week, .study]
        var profile = UserProfile.initial
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for instant in [1_772_951_819.125, 1_773_225_630.0] {
            let now = Date(timeIntervalSince1970: instant)
            profile.studySchedule.name = "Study \(instant)"
            let snapshots = profile.widgetSnapshots(for: metrics, now: now, calendar: calendar)
            XCTAssertEqual(snapshots, metrics.map {
                TimeProgressCalculator.snapshot(for: $0, profile: profile, now: now, calendar: calendar)
            })
        }
    }

    func testWidgetKeepsOnlyInputsOfItsResolvedMetrics() {
        var profile = UserProfile.initial
        profile.birthDate = Date(timeIntervalSince1970: 300_000_000)
        profile.isHealthyLifeConfigured = true
        profile.healthyLifeYears = 84
        profile.customTargetName = "Private milestone"
        profile.customTargetStartDate = Date(timeIntervalSince1970: 1_700_000_000)
        profile.customTargetDate = Date(timeIntervalSince1970: 1_900_000_000)
        profile.dailyActivity.name = "Private routine"
        profile.workActivity.name = "Private work"
        profile.studySchedule.name = "Private study"
        profile.weekStartDay = .tuesday
        profile.circleWidgetSettings.metrics = [.customLife, .workday, .study]
        profile.dashboardMetrics = [.study, .healthyLife, .customLife]

        let publicOnly = profile.widgetInputs(for: [.week, .month, .year])
        XCTAssertEqual(publicOnly.weekStartDay, .tuesday)
        XCTAssertNotEqual(publicOnly.birthDate, profile.birthDate)
        XCTAssertFalse(publicOnly.isHealthyLifeConfigured)
        XCTAssertTrue(publicOnly.customTargetName.isEmpty)
        XCTAssertTrue(publicOnly.dailyActivity.name.isEmpty)
        XCTAssertTrue(publicOnly.workActivity.name.isEmpty)
        XCTAssertTrue(publicOnly.studySchedule.name.isEmpty)
        XCTAssertNotEqual(publicOnly.dashboardMetrics, profile.dashboardMetrics)
        XCTAssertNotEqual(publicOnly.circleWidgetSettings.metrics, profile.circleWidgetSettings.metrics)

        let target = profile.widgetInputs(for: [.customLife])
        XCTAssertEqual(target.customTargetName, profile.customTargetName)
        XCTAssertEqual(target.customTargetDate, profile.customTargetDate)
        XCTAssertFalse(target.isHealthyLifeConfigured)
        XCTAssertTrue(target.studySchedule.name.isEmpty)
        let time = Date(timeIntervalSince1970: 1_750_000_000)
        for metric in MetricKind.allCases {
            XCTAssertEqual(
                TimeProgressCalculator.snapshot(for: metric, profile: profile.widgetInputs(for: [metric]), now: time),
                TimeProgressCalculator.snapshot(for: metric, profile: profile, now: time), metric.rawValue
            )
        }

        profile.isHealthyLifeConfigured = false
        let disabled = profile.widgetInputs(for: [.healthyLife])
        XCTAssertNotEqual(disabled.birthDate, profile.birthDate)
        XCTAssertEqual(TimeProgressCalculator.snapshot(for: .healthyLife, profile: disabled, now: time),
                       TimeProgressCalculator.snapshot(for: .healthyLife, profile: profile, now: time))
    }

    func testWidgetCadencesMatchCalendarAndKeepOffGridTransitions() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var profile = UserProfile.initial
        profile.workActivity = ActivitySchedule(startMinute: 67, endMinute: 193)
        let metrics: [MetricKind] = [.week, .month, .workday, .customLife]
        for month in [3, 11] {
            let day = month == 3 ? 8 : 1
            let local = DateComponents(year: 2026, month: month, day: day, hour: 0, minute: 51)
            let anchor = try XCTUnwrap(calendar.date(from: local))
            for seconds in [0.0, 19.125] {
                let now = anchor.addingTimeInterval(seconds)
                let end = try XCTUnwrap(calendar.date(byAdding: .hour, value: 2, to: now))
                let target = now.addingTimeInterval(457.5)
                profile.customTargetStartDate = anchor
                profile.customTargetDate = target
                for cadence in WidgetTimelineDates.Cadence.allCases {
                    var expected: Set<Date> = [now, end]
                    let first = try XCTUnwrap(calendar.dateInterval(of: .minute, for: now)?.end)
                    for minute in stride(from: 0, to: 120, by: cadence.rawValue) {
                        expected.insert(try XCTUnwrap(calendar.date(
                            byAdding: .minute, value: minute, to: cadence == .minute ? first : now
                        )))
                    }
                    for kind in metrics {
                        expected.formUnion(TimeProgressCalculator.transitionDates(
                            for: kind, profile: profile, after: now, through: end, calendar: calendar
                        ))
                    }
                    let schedule = WidgetTimelineDates(
                        now: now, calendar: calendar, cadence: cadence, metrics: metrics, profile: profile
                    )
                    XCTAssertEqual(schedule.dates, expected.sorted())
                    XCTAssertEqual(schedule.refreshDate, end)
                    XCTAssertTrue(schedule.dates.contains(target))
                }
            }
        }
    }

    func testPersonalSchedulesAndGoalsUseWidgetPrivacy() {
        XCTAssertEqual(
            Set(MetricKind.allCases.filter(\.hasPersonalWidgetContent)),
            [.healthyLife, .customLife, .activity, .workday, .study]
        )
    }

    @MainActor
    func testPrivacyReplacesCustomGraphicsOnlyForPersonalMetrics() throws {
        let profile = UserProfile.initial
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        func pixels(_ metric: MetricKind, _ color: Color, privacy: Bool) throws -> Data {
            let snapshot = TimeProgressCalculator.snapshot(for: metric, profile: profile, now: now)
            let view = Rectangle()
                .fill(color)
                .widgetMetric(snapshot)
                .frame(width: 48, height: 48)
                .redacted(reason: privacy ? .privacy : [])
            let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }

        for kind in MetricKind.allCases {
            XCTAssertNotEqual(
                try pixels(kind, .red, privacy: false),
                try pixels(kind, .blue, privacy: false),
                kind.rawValue
            )
            let hidesGraphics = try pixels(kind, .red, privacy: true) == pixels(kind, .blue, privacy: true)
            XCTAssertEqual(hidesGraphics, kind.hasPersonalWidgetContent, kind.rawValue)
        }
    }

    func testDefaultWidgetFollowsBothLayoutsWithoutLosingTheirSelections() {
        let configuration = DaysYetConfigurationIntent()
        var profile = UserProfile.initial
        profile.isConfigured = true
        profile.dashboardMetrics = [.workday, .study, .year]
        profile.dashboardValueStyle = .targetDate
        profile.circleWidgetSettings = CircleWidgetSettings(
            metrics: [.month, .activity, .study, .week, .year, .customLife, .workday, .study],
            valueStyle: .percentage
        )

        for layout in [WidgetLayout.rows, .circles, .rows] {
            profile.widgetLayout = layout
            XCTAssertEqual(configuration.resolvedLayout(profile: profile), layout)
            XCTAssertEqual(configuration.resolvedMetrics(profile: profile), layout == .rows
                           ? profile.normalizedDashboardMetrics : profile.circleWidgetSettings.metrics)
            XCTAssertEqual(configuration.resolvedValueStyle(profile: profile), layout == .rows ? .targetDate : .percentage)
        }
    }

    func testExistingCustomRowsStayFixedWhenTheAppChoosesCircles() {
        let configuration = DaysYetConfigurationIntent()
        configuration.followsAppSelection = false
        configuration.firstMetric = .workday
        configuration.secondMetric = .study
        configuration.thirdMetric = .month
        var profile = UserProfile.initial
        profile.widgetLayout = .circles
        profile.dashboardValueStyle = .targetDate

        XCTAssertEqual(configuration.resolvedLayout(profile: profile), .rows)
        XCTAssertEqual(configuration.resolvedMetrics(profile: profile), [.workday, .study, .month])
        XCTAssertEqual(configuration.resolvedValueStyle(profile: profile), .targetDate)
    }

    func testWidgetValueAndThemeOverridesSurviveLayoutChanges() {
        let configuration = DaysYetConfigurationIntent()
        configuration.valueStyle = .remaining
        configuration.theme = .quietForest
        var profile = UserProfile.initial
        profile.widgetTheme = .softDawn
        profile.dashboardValueStyle = .targetDate
        for layout in WidgetLayout.allCases {
            profile.widgetLayout = layout
            XCTAssertEqual(configuration.resolvedValueStyle(profile: profile), .remaining)
            XCTAssertEqual(configuration.resolvedTheme(profile: profile), .quietForest)
        }
        configuration.theme = .appSetting
        XCTAssertEqual(configuration.resolvedTheme(profile: profile), .softDawn)
    }

    func testColorsFollowTheSelectedLayoutAndRespectExplicitWidgetThemes() throws {
        let rowColor = try XCTUnwrap(WidgetColor(hex: "#112233"))
        let circleColor = try XCTUnwrap(WidgetColor(hex: "#AABBCC"))
        var profile = UserProfile.initial
        profile.widgetCustomColors = [.week: rowColor, .month: rowColor]
        profile.circleWidgetSettings.customColors = [.week: circleColor]
        let configuration = DaysYetConfigurationIntent()
        XCTAssertEqual(configuration.resolvedCustomColors(profile: profile), profile.widgetCustomColors)
        profile.widgetLayout = .circles
        XCTAssertEqual(configuration.resolvedCustomColors(profile: profile), [.week: circleColor, .month: rowColor])
        configuration.followsAppSelection = false
        XCTAssertEqual(configuration.resolvedCustomColors(profile: profile), profile.widgetCustomColors)
        for layout in WidgetLayout.allCases {
            profile.widgetLayout = layout
            configuration.followsAppSelection = true
            configuration.theme = .quietForest
            XCTAssertTrue(configuration.resolvedCustomColors(profile: profile).isEmpty)
        }
    }

    func testUnconfiguredPersonalMetricsAreSafeInEitherLayout() {
        let configuration = DaysYetConfigurationIntent()
        var profile = UserProfile.initial
        profile.dashboardMetrics = [.healthyLife, .customLife, .year]
        profile.circleWidgetSettings.metrics = [.healthyLife, .customLife, .study, .study, .workday]
        for layout in WidgetLayout.allCases {
            profile.widgetLayout = layout
            let metrics = configuration.resolvedMetrics(profile: profile)
            XCTAssertEqual(metrics.count, layout == .rows ? 3 : 5)
            XCTAssertFalse(metrics.contains(.healthyLife))
            XCTAssertFalse(metrics.contains(.customLife))
        }
        XCTAssertEqual(Array(configuration.resolvedMetrics(profile: profile).suffix(3)), [.study, .study, .workday])
    }

    func testMissingOrInvalidLayoutKeepsExistingProfileAndDefaultsToRows() throws {
        var profile = UserProfile.initial
        profile.isConfigured = true
        profile.widgetTheme = .calmSea
        profile.dashboardMetrics = [.study, .workday, .year]
        profile.circleWidgetSettings.metrics = [.study, .study, .month, .workday, .activity]
        let encoded = try JSONEncoder().encode(profile)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let invalidValues: [Any?] = [nil, "future-layout", 17]
        for value in invalidValues {
            var object = original
            object["widgetLayout"] = value
            let decoded = try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertEqual(decoded, profile)
            XCTAssertEqual(decoded.widgetLayout, .rows)
        }
    }

    @MainActor
    func testLayoutSelectionSavesAndSurvivesProfileReload() throws {
        var saved: Data?
        var initial = UserProfile.initial
        initial.circleWidgetSettings.metrics = [.activity, .workday, .study, .month, .year]
        let store = ProfileStore(profile: initial, appliesLaunchArguments: false, saveProfile: {
            saved = try? JSONEncoder().encode($0)
        })
        for layout in [WidgetLayout.circles, .rows, .circles] {
            store.update { $0.widgetLayout = layout }
            let restored = try JSONDecoder().decode(UserProfile.self, from: XCTUnwrap(saved))
            XCTAssertEqual(restored.widgetLayout, layout)
            XCTAssertEqual(restored.circleWidgetSettings, initial.circleWidgetSettings)
            XCTAssertEqual(restored.dashboardMetrics, initial.dashboardMetrics)
        }
    }
}
