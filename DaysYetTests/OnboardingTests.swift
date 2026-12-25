import Combine
import XCTest
#if os(macOS)
@testable import DaysYetMac
#else
@testable import DaysYet
#endif

final class OnboardingTests: XCTestCase {
#if DEBUG && targetEnvironment(simulator)
    @MainActor
    func testHostedUnitTestsStartWithoutTheRegularApp() {
        XCTAssertTrue(UnitTestHost.started)
    }
#endif

    func testCalendarSpecificEditorsUseTheSameGregorianLowerBound() throws {
        let now = Date(timeIntervalSince1970: 1_709_164_800)
        let calendars: [Calendar.Identifier] = [
            .gregorian, .buddhist, .chinese, .coptic, .ethiopicAmeteMihret, .ethiopicAmeteAlem,
            .hebrew, .iso8601, .indian, .islamic, .islamicCivil, .japanese, .persian,
            .republicOfChina, .islamicTabular, .islamicUmmAlQura
        ]
        for timeZone in ["Asia/Tokyo", "America/Los_Angeles", "Pacific/Kiritimati"] {
            var reference = Calendar(identifier: .gregorian)
            reference.timeZone = try XCTUnwrap(TimeZone(identifier: timeZone))
            let earliest = try XCTUnwrap(reference.date(from: DateComponents(year: 1900, month: 1, day: 1)))
            for id in calendars {
                var calendar = Calendar(identifier: id)
                calendar.timeZone = reference.timeZone
                let limits = ProfileDateLimits(now: now, calendar: calendar)
                XCTAssertEqual(limits.birthDates, earliest...now)
                let horizon = try XCTUnwrap(calendar.date(byAdding: .year, value: 100, to: now))
                XCTAssertEqual(limits.startDates, earliest...horizon.addingTimeInterval(-60))
                XCTAssertEqual(limits.targetDates(after: now), now.addingTimeInterval(60)...horizon)
                XCTAssertEqual(limits.targetDates(after: limits.startDates.upperBound), horizon...horizon)
                let laterStart = horizon.addingTimeInterval(3600)
                let minimum = laterStart.addingTimeInterval(60)
                XCTAssertEqual(limits.targetDates(after: laterStart), minimum...minimum)
            }
        }
    }

    func testUnreadableOrUnsupportedAgeDoesNotLoseOtherSettingsOrShowAFictitiousGoal() throws {
        var source = UserProfile.initial
        source.isConfigured = true
        source.isHealthyLifeConfigured = true
        source.customTargetName = "Keep"
        source.workActivity.name = "Work"
        let data = try JSONEncoder().encode(source)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for invalid in [nil, NSNull(), "75", true, -1, 49.99, 110.01, 1e100] as [Any?] {
            json["healthyLifeYears"] = invalid
            let loaded = try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertTrue(loaded.isConfigured)
            XCTAssertFalse(loaded.isHealthyLifeConfigured)
            XCTAssertEqual(loaded.healthyLifeYears, UserProfile.initial.healthyLifeYears)
            XCTAssertEqual(loaded.birthDate, source.birthDate)
            XCTAssertEqual(loaded.customTargetName, source.customTargetName)
            XCTAssertEqual(loaded.workActivity, source.workActivity)
            XCTAssertTrue(TimeProgressCalculator.snapshot(for: .healthyLife, profile: loaded).requiresSetup)
        }
    }

    func testInvalidSetupFlagCannotExposeAnUnconfirmedGoal() throws {
        var profile = UserProfile.initial
        profile.isConfigured = true
        profile.healthyLifeYears = 82.5
        profile.customTargetName = "Retained"
        let data = try JSONEncoder().encode(profile)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for flag in [NSNull(), "true", 1, []] as [Any] {
            object["isHealthyLifeConfigured"] = flag
            let encoded = try JSONSerialization.data(withJSONObject: object)
            let restored = try JSONDecoder().decode(UserProfile.self, from: encoded)
            XCTAssertTrue(restored.isConfigured)
            XCTAssertFalse(restored.isHealthyLifeConfigured)
            XCTAssertEqual(restored.healthyLifeYears, 82.5)
            XCTAssertEqual(restored.customTargetName, profile.customTargetName)
            XCTAssertTrue(TimeProgressCalculator.snapshot(for: .healthyLife, profile: restored).requiresSetup)
        }
    }

    func testAgeBoundsAndFractionalGoalsSurviveLoadingAndEditing() throws {
        var profile = UserProfile.initial
        profile.isConfigured = true
        profile.isHealthyLifeConfigured = true
        for valid in [50, 73.5, 110] as [Double] {
            profile.healthyLifeYears = valid
            var decoded = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(profile))
            XCTAssertEqual(decoded.healthyLifeYears, valid)
            XCTAssertTrue(decoded.isHealthyLifeConfigured)
            for invalid in [Double.infinity, -.infinity, .nan, 49, 111] {
                decoded.healthyLifeYears = invalid
                XCTAssertEqual(decoded.healthyLifeYears, valid)
            }
            XCTAssertFalse(TimeProgressCalculator.snapshot(for: .healthyLife, profile: decoded).requiresSetup)
        }
    }

    @MainActor
    func testInvalidOnboardingGoalKeepsHealthyLifeOptional() {
        let store = ProfileStore(profile: .initial, appliesLaunchArguments: false, saveProfile: { _ in })
        store.completeOnboarding(birthDate: .now, healthyLifeYears: .infinity)
        XCTAssertTrue(store.profile.isConfigured)
        XCTAssertFalse(store.profile.isHealthyLifeConfigured)
        XCTAssertEqual(store.profile.dashboardMetrics, [.week, .month, .year])
    }

#if DEBUG
    @MainActor
    func testScreenshotLaunchesNeverReadSaveOrResetTheRealProfile() {
        for arguments in [
            ["--screenshot-onboarding"],
            ["--screenshot-mode"],
            ["--screenshot-mode", "--screenshot-onboarding"]
        ] {
            var loads = 0
            var saves = 0
            var resets = 0
            func load() -> UserProfile {
                loads += 1
                var saved = UserProfile.initial
                saved.customTargetName = "Saved"
                return saved
            }
            let store = ProfileStore(
                profile: load(),
                launchArguments: arguments,
                resetProfile: { _ in resets += 1; return true },
                saveProfile: { _ in saves += 1 }
            )
            XCTAssertNotEqual(store.profile.customTargetName, "Saved")
            XCTAssertEqual(store.profile.isConfigured, !arguments.contains("--screenshot-onboarding"))
            store.completeOnboarding(birthDate: nil, healthyLifeYears: 80)
            store.update { $0.customTargetName = "Sample" }
            XCTAssertTrue(store.profile.isConfigured)
            XCTAssertEqual(store.profile.customTargetName, "Sample")
            store.reset()
            XCTAssertFalse(store.profile.isConfigured)
            XCTAssertEqual(loads, 0)
            XCTAssertEqual(saves, 0)
            XCTAssertEqual(resets, 0)
        }
    }
#endif

    @MainActor
    func testUnusableStoredDatesRequireRecoveryAndCanBeRetriedWithoutLosingData() throws {
        let suite = "DaysYetTests.dates.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "user-profile-v1"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        var profile = UserProfile.initial
        profile.customTargetName = "Saved milestone"
        profile.isConfigured = true
        let valid = try encoder.encode(profile)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        for field in ["birthDate", "customTargetStartDate", "customTargetDate"] {
            for value in [-1e35, 1e35] {
                var changed = object
                changed[field] = value
                let bytes = try JSONSerialization.data(withJSONObject: changed)
                defaults.set(bytes, forKey: key)
                let store = ProfileStore(
                    profile: ProfileRepository.read(from: defaults), appliesLaunchArguments: false,
                    resetProfile: { _ in XCTFail("Unexpected reset"); return false },
                    saveProfile: { _ in XCTFail("Unexpected save") }
                )
                XCTAssertTrue(store.needsRecovery, field)
                XCTAssertEqual(defaults.data(forKey: key), bytes)
                defaults.set(valid, forKey: key)
                store.retryReadingProfile()
                XCTAssertFalse(store.needsRecovery)
                XCTAssertEqual(store.profile, try XCTUnwrap(ProfileRepository.read(from: defaults)))
                XCTAssertEqual(store.profile.customTargetName, "Saved milestone")
            }
        }
    }

    func testLegacyMilestoneCanUseBirthDateOutsideCurrentEditorLimits() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        var profile = UserProfile.initial
        profile.birthDate = Date(timeIntervalSince1970: -3_155_673_600)
        profile.customTargetDate = Date(timeIntervalSince1970: 10_000_000_000)
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(profile)) as? [String: Any])
        data.removeValue(forKey: "customTargetStartDate")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let restored = try decoder.decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertEqual(restored.birthDate, profile.birthDate)
        XCTAssertEqual(restored.customTargetStartDate, profile.birthDate)
        XCTAssertEqual(restored.customTargetDate, profile.customTargetDate)
    }

    @MainActor
    func testInvalidDateEditsCannotPublishOrSaveAnUnreadableProfile() throws {
        let profile = UserProfile.initial
        let store = ProfileStore(
            profile: profile, appliesLaunchArguments: false,
            saveProfile: { _ in XCTFail("Unexpected save") }
        )
        var notifications = 0
        let observer = store.$profile.dropFirst().sink { _ in notifications += 1 }
        defer { observer.cancel() }
        for seconds in [Double.nan, .infinity, -.infinity, 1e30, -1e30] {
            for field in [\UserProfile.birthDate, \.customTargetStartDate, \.customTargetDate] {
                var changed = profile
                changed[keyPath: field] = Date(timeIntervalSince1970: seconds)
                XCTAssertThrowsError(try JSONEncoder().encode(changed))
                store.update { $0 = changed }
            }
        }
        XCTAssertEqual(store.profile, profile)
        XCTAssertEqual(notifications, 0)
    }

    @MainActor
    func testUnavailableSuiteKeepsRecoveryClosedToChangesUntilItCanReadAgain() throws {
        let suite = "DaysYetTests.availability.\(UUID().uuidString)"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        var original = UserProfile.initial
        original.customTargetName = "Existing goal"
        original.isConfigured = true
        XCTAssertTrue(ProfileRepository.save(original, to: storage))
        let data = try XCTUnwrap(storage.data(forKey: "user-profile-v1"))
        var current: UserDefaults?
        let store = ProfileStore(
            profile: ProfileRepository.read(from: current), appliesLaunchArguments: false,
            resetProfile: { ProfileRepository.reset(onlyIfUnreadable: $0, in: current) },
            saveProfile: { _ in XCTFail("Unexpected save") }
        )
        XCTAssertTrue(store.needsRecovery)
        XCTAssertFalse(ProfileRepository.save(.initial, to: current))
        store.retryReadingProfile()
        store.discardUnreadableProfile()
        XCTAssertTrue(store.needsRecovery)
        store.update { _ in XCTFail("Unexpected edit") }
        current = storage
        store.retryReadingProfile()
        XCTAssertFalse(store.needsRecovery)
        XCTAssertEqual(store.profile.customTargetName, original.customTargetName)
        XCTAssertEqual(storage.data(forKey: "user-profile-v1"), data)
    }

    @MainActor
    func testReturningSuiteIsCheckedBeforeDeletingAnUnreadableValue() throws {
        let suite = "DaysYetTests.returning.\(UUID().uuidString)"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let key = "user-profile-v1"
        var original = UserProfile.initial
        original.customTargetName = "Back online"
        XCTAssertTrue(ProfileRepository.save(original, to: storage))
        let data = try XCTUnwrap(storage.data(forKey: key))
        // Simulate the suite returning between the retry and the deletion.
        var available = false
        let store = ProfileStore(
            profile: ProfileRepository.read(from: available ? storage : nil), appliesLaunchArguments: false,
            resetProfile: { onlyIfUnreadable in
                available = true
                XCTAssertTrue(onlyIfUnreadable)
                return ProfileRepository.reset(onlyIfUnreadable: onlyIfUnreadable, in: storage)
            },
            saveProfile: { _ in XCTFail("Unexpected save") }
        )
        store.discardUnreadableProfile()
        XCTAssertTrue(store.needsRecovery)
        XCTAssertEqual(storage.data(forKey: key), data)
        store.retryReadingProfile()
        XCTAssertEqual(store.profile.customTargetName, original.customTargetName)
        XCTAssertFalse(store.needsRecovery)

        storage.set("invalid", forKey: key)
        XCTAssertTrue(ProfileRepository.reset(onlyIfUnreadable: true, in: storage))
        XCTAssertNil(storage.object(forKey: key))
        XCTAssertEqual(ProfileRepository.read(from: storage)?.isConfigured, false)
    }

    @MainActor
    func testFailedOrdinaryResetRetainsTheCurrentProfile() {
        var original = UserProfile.initial
        original.isConfigured = true
        original.customTargetName = "Do not discard"
        let store = ProfileStore(
            profile: original, appliesLaunchArguments: false,
            resetProfile: { onlyIfUnreadable in
                XCTAssertFalse(onlyIfUnreadable)
                return false
            },
            saveProfile: { _ in XCTFail("Unexpected save") }
        )
        store.reset()
        XCTAssertTrue(store.needsRecovery)
        XCTAssertEqual(store.profile, original)
        store.retryReadingProfile()
        XCTAssertFalse(store.needsRecovery)
        XCTAssertEqual(store.profile, original)
    }

    @MainActor
    func testMissingAndUnreadableProfilesHaveDifferentLaunchPaths() throws {
        let suite = "DaysYetTests.recovery.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "user-profile-v1"
        XCTAssertEqual(ProfileRepository.read(from: defaults)?.isConfigured, false)
        XCTAssertNil(defaults.object(forKey: key))
        defaults.set("unexpected type", forKey: key)
        XCTAssertNil(ProfileRepository.read(from: defaults))
        XCTAssertEqual(defaults.string(forKey: key), "unexpected type")

        for invalid in [Data(), Data([0xff]), Data("{}".utf8), Data("{\"birthDate\":0}".utf8)] {
            defaults.set(invalid, forKey: key)
            let store = ProfileStore(
                profile: ProfileRepository.read(from: defaults), appliesLaunchArguments: false,
                resetProfile: { _ in XCTFail("Unexpected reset"); return false },
                saveProfile: { _ in XCTFail("Unexpected save") }
            )
            XCTAssertTrue(store.needsRecovery)
            store.completeOnboarding(birthDate: nil, healthyLifeYears: 80)
            store.update { _ in XCTFail("Unexpected edit") }
            store.reset()
            store.retryReadingProfile()
            XCTAssertTrue(store.needsRecovery)
            XCTAssertFalse(store.profile.isConfigured)
            XCTAssertEqual(defaults.data(forKey: key), invalid)

            var restored = UserProfile.initial
            restored.isConfigured = true
            restored.customTargetName = "Recovered"
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            let data = try encoder.encode(restored)
            defaults.set(data, forKey: key)
            store.retryReadingProfile()
            XCTAssertFalse(store.needsRecovery)
            XCTAssertTrue(store.profile.isConfigured)
            XCTAssertEqual(store.profile.customTargetName, "Recovered")
            XCTAssertEqual(defaults.data(forKey: key), data)
        }
    }

    @MainActor
    func testRecoveryChecksAgainBeforeDiscardingAndThenResumesEdits() {
        for repaired in [true, false] {
            var restores = 0
            var resets = 0
            var saved: [UserProfile] = []
            func read() -> UserProfile? {
                restores += 1
                guard repaired, restores > 1 else { return nil }
                var profile = UserProfile.initial
                profile.customTargetName = "Keep this"
                return profile
            }
            let store = ProfileStore(
                profile: read(), appliesLaunchArguments: false,
                resetProfile: { _ in resets += 1; return true }, saveProfile: { saved.append($0) }
            )
            XCTAssertTrue(store.needsRecovery)
            store.discardUnreadableProfile()
            XCTAssertFalse(store.needsRecovery)
            XCTAssertEqual(resets, repaired ? 0 : 1)
            if repaired { XCTAssertEqual(store.profile.customTargetName, "Keep this") }
            XCTAssertTrue(saved.isEmpty)
            store.update { $0.customTargetName = "New edit" }
            store.retryReadingProfile()
            store.discardUnreadableProfile()
            XCTAssertEqual(restores, 2)
            XCTAssertEqual(resets, repaired ? 0 : 1)
            XCTAssertEqual(saved, [store.profile])
            XCTAssertEqual(store.profile.customTargetName, "New edit")
        }
    }

    @MainActor
    func testOrdinaryEditsAndResetsPersistEvenWhenLaunchOverridesAreIgnored() {
        var saved: [UserProfile] = []
        var resets = 0
        var initial = UserProfile.initial
        initial.customTargetName = "Saved"
        let store = ProfileStore(
            profile: initial, appliesLaunchArguments: false,
            launchArguments: ["--screenshot-onboarding"],
            resetProfile: { _ in resets += 1; return true },
            saveProfile: { saved.append($0) }
        )
        XCTAssertEqual(store.profile, initial)
        store.completeOnboarding(birthDate: nil, healthyLifeYears: 85)
        XCTAssertEqual(saved, [store.profile])
        store.reset()
        XCTAssertEqual(resets, 1)
        XCTAssertFalse(store.profile.isConfigured)
        store.update { $0.customTargetName = "Next" }
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved.last?.customTargetName, "Next")
    }

    @MainActor
    func testUnchangedNormalizedSettingsSkipPublicationAndStorage() {
        var saved = 0
        let store = ProfileStore(profile: .initial, appliesLaunchArguments: false, saveProfile: { _ in saved += 1 })
        store.update { $0.dailyActivity.startMinute = 0 }
        XCTAssertEqual(saved, 1)
        var published = 0
        let subscription = store.$profile.dropFirst().sink { _ in published += 1 }
        defer { subscription.cancel() }
        store.setDashboardMetric(.week, at: 0)
        store.setCircleWidgetMetric(.week, at: 0)
        store.update { $0.dailyActivity.startMinute = -5 }
        store.update { $0.widgetTheme = .vividNight }
        XCTAssertEqual(published, 0)
        XCTAssertEqual(saved, 1)
        store.update { $0.widgetTheme = .softDawn }
        XCTAssertEqual(published, 1)
        XCTAssertEqual(saved, 2)
        XCTAssertEqual(store.profile.widgetTheme, .softDawn)
    }

    @MainActor
    func testDeferringSetupPersistsWithoutSavingDraftValuesOrChangingTargetDate() throws {
        var original = UserProfile.initial
        original.customTargetName = "Trip"
        var saved: UserProfile?
        let store = ProfileStore(profile: original, appliesLaunchArguments: false, saveProfile: { saved = $0 })

        store.completeOnboarding(birthDate: nil, healthyLifeYears: 100)

        let restored = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(XCTUnwrap(saved)))
        XCTAssertTrue(restored.isConfigured)
        XCTAssertFalse(restored.isHealthyLifeConfigured)
        XCTAssertEqual(restored.dashboardMetrics, [.week, .month, .year])
        XCTAssertEqual(restored.birthDate, original.birthDate)
        XCTAssertEqual(restored.healthyLifeYears, original.healthyLifeYears)
        XCTAssertEqual(restored.customTargetName, original.customTargetName)
        XCTAssertEqual(restored.customTargetStartDate, original.customTargetStartDate)
        XCTAssertEqual(restored.customTargetDate, original.customTargetDate)
        XCTAssertTrue(TimeProgressCalculator.snapshot(for: .healthyLife, profile: restored).requiresSetup)
    }

    @MainActor
    func testEnteringBirthDateCompletesSetupAndIncludesHealthyGoal() throws {
        let store = ProfileStore(profile: .initial, appliesLaunchArguments: false, saveProfile: { _ in })
        let birthDate = Date(timeIntervalSince1970: 631_152_000)
        store.completeOnboarding(birthDate: birthDate, healthyLifeYears: 85)

        XCTAssertTrue(store.profile.isConfigured)
        XCTAssertTrue(store.profile.isHealthyLifeConfigured)
        XCTAssertEqual(store.profile.birthDate, birthDate)
        XCTAssertEqual(store.profile.healthyLifeYears, 85)
        XCTAssertEqual(store.profile.dashboardMetrics, [.month, .year, .healthyLife])
        let snapshot = TimeProgressCalculator.snapshot(for: .healthyLife, profile: store.profile, now: birthDate)
        XCTAssertFalse(snapshot.requiresSetup)
        XCTAssertEqual(snapshot.remainingFraction, 1)
    }

    @MainActor
    func testLaterEditorOnlyEnablesHealthyGoalWhenSavedAndKeepsWidgetSelection() {
        let store = ProfileStore(profile: .initial, appliesLaunchArguments: false, saveProfile: { _ in })
        store.completeOnboarding(birthDate: nil, healthyLifeYears: 75)
        var draft = store.profile
        draft.birthDate = Date(timeIntervalSince1970: 946_684_800)
        draft.healthyLifeYears = 90
        draft.customTargetName = "Unrelated edit"

        XCTAssertFalse(store.profile.isHealthyLifeConfigured)
        store.saveMetricSettings(.week, from: draft)
        XCTAssertFalse(store.profile.isHealthyLifeConfigured)
        store.saveMetricSettings(.healthyLife, from: draft)

        XCTAssertTrue(store.profile.isHealthyLifeConfigured)
        XCTAssertEqual(store.profile.birthDate, draft.birthDate)
        XCTAssertEqual(store.profile.healthyLifeYears, draft.healthyLifeYears)
        XCTAssertEqual(store.profile.dashboardMetrics, [.week, .month, .year])
        XCTAssertEqual(store.profile.customTargetName, "")
        XCTAssertFalse(TimeProgressCalculator.snapshot(for: .healthyLife, profile: store.profile).requiresSetup)
    }

    func testUnconfiguredHealthyGoalDoesNotExposeSampleCountdownPercentageOrDate() {
        var profile = UserProfile.initial
        profile.isConfigured = true
        let snapshot = TimeProgressCalculator.snapshot(for: .healthyLife, profile: profile)
        let notSet = L10n.text("未設定", "Not set")

        XCTAssertTrue(snapshot.requiresSetup)
        XCTAssertFalse(snapshot.hasScheduledTime)
        XCTAssertEqual(snapshot.remainingFraction, 0)
        XCTAssertEqual(snapshot.percentageText, "—")
        XCTAssertEqual(snapshot.percentageRemainingText, notSet)
        XCTAssertEqual(snapshot.targetDateText(), notSet)
        XCTAssertTrue(snapshot.countdown.components.isEmpty)
        for style in MetricValueStyle.allCases {
            for compact in [false, true] {
                XCTAssertEqual(snapshot.valueText(style: style, compact: compact), notSet)
            }
            XCTAssertEqual(snapshot.secondarySummary(excluding: style), snapshot.context)
        }
        XCTAssertTrue(snapshot.accessibilitySummary.contains(notSet))
        XCTAssertFalse(snapshot.accessibilitySummary.contains("%"))
    }

    func testLegacyProfilesKeepTheirExistingHealthyGoalSetupState() throws {
        for wasConfigured in [false, true] {
            var profile = UserProfile.initial
            profile.isConfigured = wasConfigured
            profile.birthDate = Date(timeIntervalSince1970: 946_684_800)
            profile.healthyLifeYears = 83
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
            object.removeValue(forKey: "isHealthyLifeConfigured")
            let restored = try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: object))

            XCTAssertEqual(restored.isHealthyLifeConfigured, wasConfigured)
            XCTAssertEqual(restored.birthDate, profile.birthDate)
            XCTAssertEqual(restored.healthyLifeYears, profile.healthyLifeYears)
        }
    }

    func testExplicitWidgetSelectionsAfterDeferringShowSetupUntilBirthDateIsSaved() {
        var profile = UserProfile.initial
        profile.isConfigured = true
        let rows = DaysYetConfigurationIntent()
        rows.followsAppSelection = false
        rows.thirdMetric = .healthyLife
        let circles = DaysYetCircleConfigurationIntent()
        circles.firstMetric = .healthyLife

        let metrics = [rows.resolvedMetrics(profile: profile)[2], circles.resolvedMetrics(profile: profile)[0],
                       LockScreenMetricOption.healthyLife.resolved(profile: profile)]
        for metric in metrics {
            XCTAssertEqual(metric, .healthyLife)
            XCTAssertTrue(TimeProgressCalculator.snapshot(for: metric, profile: profile).requiresSetup)
        }
        profile.isHealthyLifeConfigured = true
        for metric in metrics {
            XCTAssertFalse(TimeProgressCalculator.snapshot(for: metric, profile: profile).requiresSetup)
        }
    }
}
