import AppKit
import Combine
import XCTest
@testable import DaysYetMac

final class MacWidgetSelectionTests: XCTestCase {
    @MainActor
    func testDefaultHoverOpensDetailsWithoutMagnifying() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                XCTAssertFalse(controller.preferences.magnifiesOnHover)
                var magnifications: [[MetricKind: CGFloat]] = []
                let observation = controller.$sideHoverPresentation.sink { magnifications.append($0.magnifications) }
                defer { observation.cancel() }

                try await openFirstRow(controller)
                XCTAssertEqual(controller.hoveredMetric, .week)
                controller.hoverChanged(false)
                let closed = try await eventually { !controller.isExpanded }

                XCTAssertTrue(closed)
                XCTAssertTrue(magnifications.allSatisfy(\.isEmpty))
            }
        }
    }

    @MainActor
    func testEnabledMagnificationFollowsTheHoveredRowAndClearsOnExit() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true
                controller.preferences.hoverScale = 1.8
                controller.metricHoverChanged(.month, hovering: true)
                let opened = try await eventually {
                    controller.hoverMagnifications[.month] == 1.8 && controller.selectedMetric == .month
                        && controller.isExpanded
                }
                XCTAssertTrue(opened)

                controller.metricHoverChanged(.year, hovering: true)
                controller.metricHoverChanged(.month, hovering: false)
                let moved = try await eventually {
                    controller.hoverMagnifications[.year] == 1.8
                        && (controller.hoverMagnifications[.month] ?? 1) == 1
                        && controller.selectedMetric == .year
                }
                XCTAssertTrue(moved)
                XCTAssertEqual(controller.hoveredMetric, .year)

                controller.hoverChanged(false)
                let closed = try await eventually {
                    controller.hoverMagnifications.isEmpty && !controller.isExpanded
                }
                XCTAssertTrue(closed)
                XCTAssertNil(controller.hoveredMetric)
            }
        }
    }

    @MainActor
    func testSideDetailsKeepTheSelectedCircleMagnifiedUntilThePointerLeaves() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true
                controller.preferences.hoverScale = 1.8
                controller.sideHoverChanged(inside: true, metric: .month)
                let opened = try await eventually {
                    controller.isExpanded && controller.hoverMagnifications == [.month: 1.8]
                }
                XCTAssertTrue(opened)

                // The detail surface is inside the widget without directly
                // hovering any circle's fixed row or magnified overflow.
                controller.sideHoverChanged(inside: true, metric: nil)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(controller.selectedMetric, .month)
                XCTAssertEqual(controller.hoverMagnifications, [.month: 1.8])
                XCTAssertTrue(controller.isExpanded)

                controller.sideHoverChanged(inside: true, metric: .year)
                controller.sideHoverChanged(inside: true, metric: nil)
                XCTAssertEqual(controller.hoveredMetric, .year)
                XCTAssertEqual(controller.selectedMetric, .year)
                let moved = try await eventually {
                    controller.hoverMagnifications == [.year: 1.8] && controller.selectionPosition == 2
                }
                XCTAssertTrue(moved, "Moving into the new details must keep magnifying their circle.")
                XCTAssertTrue(controller.isExpanded)

                controller.sideHoverChanged(inside: false, metric: nil)
                XCTAssertNil(controller.hoveredMetric)
                XCTAssertFalse(controller.isExpanded)
                let settled = try await eventually { controller.hoverMagnifications.isEmpty }
                XCTAssertTrue(settled)
            }
        }
    }

    @MainActor
    func testEnteringPinnedSideDetailsMagnifiesTheSelectedCircleAgain() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true
                controller.preferences.keepDetailsOpen = true
                controller.sideHoverChanged(inside: true, metric: .month)
                let opened = try await eventually {
                    controller.hoverMagnifications[.month] == controller.preferences.hoverScale
                }
                XCTAssertTrue(opened)

                controller.sideHoverChanged(inside: false, metric: nil)
                XCTAssertNil(controller.hoveredMetric)
                XCTAssertTrue(controller.isExpanded)
                let settled = try await eventually { controller.hoverMagnifications.isEmpty }
                XCTAssertTrue(settled)

                controller.sideHoverChanged(inside: true, metric: nil)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(controller.selectedMetric, .month)
                XCTAssertTrue(controller.isExpanded)
                let magnified = try await eventually {
                    controller.hoverMagnifications[.month] == controller.preferences.hoverScale
                }
                XCTAssertTrue(magnified)
                controller.sideHoverChanged(inside: false, metric: nil)
            }
        }
    }

    @MainActor
    func testClosedSideSurfaceDoesNotRestoreThePreviousDetailHover() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true
                controller.sideHoverChanged(inside: true, metric: .month)
                XCTAssertTrue(controller.isExpanded)
                XCTAssertEqual(controller.selectedMetric, .month)

                controller.sideHoverChanged(inside: false, metric: nil)
                let settled = try await eventually { controller.hoverMagnifications.isEmpty }
                XCTAssertTrue(settled)
                XCTAssertFalse(controller.isExpanded)

                controller.sideHoverChanged(inside: true, metric: nil)
                XCTAssertNil(controller.hoveredMetric)
                XCTAssertEqual(controller.selectedMetric, .month)
                XCTAssertFalse(controller.isExpanded)
                XCTAssertTrue(controller.hoverMagnifications.isEmpty)
                controller.sideHoverChanged(inside: false, metric: nil)
            }
        }
    }

    @MainActor
    func testEnabledSideHoverSelectsAndOpensDetailsWithoutWaiting() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true

                controller.metricHoverChanged(.month, hovering: true)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(controller.selectedMetric, .month)
                XCTAssertEqual(controller.selectionPosition, 1)
                XCTAssertTrue(controller.isExpanded, "Details must open with the initial magnification.")

                controller.metricHoverChanged(.year, hovering: true)
                controller.metricHoverChanged(.month, hovering: false)
                XCTAssertEqual(controller.hoveredMetric, .year)
                XCTAssertEqual(controller.selectedMetric, .year, "Details must change with the newly hovered circle.")
                XCTAssertTrue(controller.isExpanded)
            }
        }
    }

    @MainActor
    func testEnabledSideHoverClosesDetailsImmediatelyUnlessPinned() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            for pinned in [false, true] {
                try await withController(edge: edge) { controller in
                    controller.preferences.magnifiesOnHover = true
                    controller.preferences.keepDetailsOpen = pinned
                    controller.metricHoverChanged(.month, hovering: true)
                    XCTAssertTrue(controller.isExpanded)
                    let magnified = try await eventually {
                        controller.hoverMagnifications[.month] == controller.preferences.hoverScale
                    }
                    XCTAssertTrue(magnified)

                    controller.hoverChanged(false)
                    XCTAssertNil(controller.hoveredMetric)
                    XCTAssertEqual(controller.isExpanded, pinned,
                                   "Unpinned details must start closing when magnification starts shrinking.")
                    let settled = try await eventually { controller.hoverMagnifications.isEmpty }
                    XCTAssertTrue(settled)
                    XCTAssertEqual(controller.isExpanded, pinned)
                    XCTAssertEqual(controller.selectedMetric, .month)
                }
            }
        }
    }

    @MainActor
    func testExplicitlyClosedMagnifiedDetailsStayClosedWhileStillHovered() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true
                controller.metricHoverChanged(.month, hovering: true)
                let magnified = try await eventually {
                    controller.hoverMagnifications[.month] == controller.preferences.hoverScale
                }
                XCTAssertTrue(magnified)

                var synchronized = false
                var reopened = false
                let configurationObservation = controller.$displays.dropFirst().sink { _ in
                    synchronized = true
                }
                let expansionObservation = controller.$isExpanded.dropFirst().sink {
                    if $0 { reopened = true }
                }
                defer {
                    configurationObservation.cancel()
                    expansionObservation.cancel()
                }

                controller.closeDetails()
                XCTAssertFalse(controller.isExpanded)
                XCTAssertEqual(controller.hoveredMetric, .month)
                // Closing queues a preference notification. Wait until its
                // synchronization has run without guessing a timer duration.
                let drained = try await eventually { synchronized }
                XCTAssertTrue(drained)
                await Task.yield()
                await Task.yield()
                XCTAssertFalse(reopened, "A preference notification must not reopen explicitly closed details.")
                XCTAssertFalse(controller.isExpanded)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(controller.selectedMetric, .month)
            }
        }
    }

    @MainActor
    func testEnablingMagnificationCommitsPendingHoverAndKeepsTheLatestSelection() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.metricHoverChanged(.year, hovering: true)
                XCTAssertNil(controller.selectedMetric)
                XCTAssertFalse(controller.isExpanded)

                controller.preferences.magnifiesOnHover = true
                // Apply the preference synchronously through the public widget
                // action, without making the test depend on the hover timeout.
                controller.showWidget()
                XCTAssertEqual(controller.selectedMetric, .year)
                XCTAssertTrue(controller.isExpanded)

                var laterSelections: [MetricKind?] = []
                let observation = controller.$selectedMetric.dropFirst().sink {
                    laterSelections.append($0)
                }
                defer { observation.cancel() }
                controller.metricHoverChanged(.month, hovering: true)
                controller.metricHoverChanged(.year, hovering: false)
                XCTAssertEqual(controller.selectedMetric, .month)
                let settled = try await eventually {
                    controller.selectionPosition == 1
                        && controller.hoverMagnifications[.month] == controller.preferences.hoverScale
                }
                XCTAssertTrue(settled)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(controller.selectedMetric, .month)
                XCTAssertEqual(laterSelections, [.month], "A pending hover must not restore the previous row.")
            }
        }
    }

    @MainActor
    func testEnabledMagnificationRetargetsDuringMovementToTheLatestHover() async throws {
        try requireMotion()
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.preferences.magnifiesOnHover = true
                try await openFirstRow(controller)
                var retargeted = false
                var laterSelections: [MetricKind?] = []
                let selectionObservation = controller.$selectedMetric.dropFirst().sink {
                    if retargeted { laterSelections.append($0) }
                }
                let positionObservation = controller.$selectionPosition.dropFirst().sink { position in
                    guard !retargeted, controller.selectedMetric == .year,
                          position > 0, position < 2 else { return }
                    retargeted = true
                    // Retarget on an actual animation frame rather than after
                    // a sleep that may run before or after the movement.
                    controller.metricHoverChanged(.month, hovering: true)
                    controller.metricHoverChanged(.year, hovering: false)
                    XCTAssertEqual(controller.hoveredMetric, .month)
                    XCTAssertEqual(controller.selectedMetric, .month)
                }
                defer {
                    selectionObservation.cancel()
                    positionObservation.cancel()
                }

                controller.metricHoverChanged(.year, hovering: true)
                XCTAssertEqual(controller.selectedMetric, .year)
                let settled = try await eventually {
                    retargeted && controller.selectedMetric == .month && controller.selectionPosition == 1
                        && controller.hoverMagnifications == [.month: controller.preferences.hoverScale]
                }
                XCTAssertTrue(settled)
                XCTAssertTrue(retargeted)
                XCTAssertTrue(controller.isExpanded)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(laterSelections, [.month])
            }
        }
    }

    @MainActor
    func testDisablingMagnificationWhileHoveringPreservesDetailInteraction() async throws {
        try await withController { controller in
            controller.preferences.magnifiesOnHover = true
            controller.preferences.hoverScale = 1.8
            try await openFirstRow(controller)
            let magnified = try await eventually { controller.hoverMagnifications[.week] == 1.8 }
            XCTAssertTrue(magnified)

            controller.preferences.magnifiesOnHover = false
            let restored = try await eventually { controller.hoverMagnifications.isEmpty }
            XCTAssertTrue(restored)
            XCTAssertEqual(controller.hoveredMetric, .week)
            XCTAssertEqual(controller.selectedMetric, .week)
            XCTAssertTrue(controller.isExpanded)

            controller.metricHoverChanged(.month, hovering: true)
            let selected = try await eventually { controller.selectedMetric == .month }
            XCTAssertTrue(selected)
            XCTAssertEqual(controller.hoveredMetric, .month)
            XCTAssertTrue(controller.isExpanded)
            XCTAssertTrue(controller.hoverMagnifications.isEmpty)

            controller.hoverChanged(false)
            let closed = try await eventually { !controller.isExpanded }
            XCTAssertTrue(closed)
        }
    }

    @MainActor
    func testChangingMagnificationWhileHoveringUsesTheNewSize() async throws {
        try await withController { controller in
            controller.preferences.magnifiesOnHover = true
            controller.preferences.hoverScale = 1.8
            try await openFirstRow(controller)
            let magnified = try await eventually { controller.hoverMagnifications[.week] == 1.8 }
            XCTAssertTrue(magnified)

            controller.preferences.hoverScale = 1.1
            let resized = try await eventually { controller.hoverMagnifications[.week] == 1.1 }

            XCTAssertTrue(resized)
            XCTAssertEqual(controller.hoveredMetric, .week)
            XCTAssertTrue(controller.isExpanded)
        }
    }

    @MainActor
    func testHidingOrChangingEdgesClearsMagnification() async throws {
        // A nil destination hides the widget; the others move it to a new edge.
        for destination: MacWidgetEdge? in [nil, .right, .top] {
            try await withController { controller in
                controller.preferences.magnifiesOnHover = true
                controller.preferences.hoverScale = 1.8
                controller.metricHoverChanged(.month, hovering: true)
                let magnified = try await eventually { controller.hoverMagnifications[.month] == 1.8 }
                XCTAssertTrue(magnified)

                if let destination {
                    controller.preferences.edge = destination
                } else {
                    controller.hideWidget()
                }
                let cleared = try await eventually {
                    controller.hoverMagnifications.isEmpty && controller.hoveredMetric == nil && !controller.isExpanded
                }
                XCTAssertTrue(cleared)
                try await Task.sleep(for: .milliseconds(200))
                XCTAssertTrue(controller.hoverMagnifications.isEmpty)
                XCTAssertNil(controller.hoveredMetric)
                XCTAssertFalse(controller.isExpanded)
            }
        }
    }

    @MainActor
    func testSideHoverPublishesImmediatelyAndIgnoresAnOldRowsExit() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                var publishedHovers: [MetricKind?] = []
                let observation = controller.$hoveredMetric.dropFirst().sink {
                    publishedHovers.append($0)
                }
                defer { observation.cancel() }

                controller.metricHoverChanged(.month, hovering: true)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(publishedHovers, [.month])
                XCTAssertNil(controller.selectedMetric)
                XCTAssertFalse(controller.isExpanded)

                controller.metricHoverChanged(.year, hovering: true)
                controller.metricHoverChanged(.month, hovering: false)
                XCTAssertEqual(controller.hoveredMetric, .year)
                XCTAssertEqual(publishedHovers, [.month, .year])
                XCTAssertNil(controller.selectedMetric)

                controller.metricHoverChanged(.year, hovering: false)
                XCTAssertNil(controller.hoveredMetric)
                XCTAssertEqual(publishedHovers, [.month, .year, nil])
            }
        }
    }

    @MainActor
    func testLeavingTheRowOrWidgetClearsHoverWhileDetailsStayPinned() async throws {
        try await withController { controller in
            controller.preferences.keepDetailsOpen = true
            let pinned = try await eventually { controller.isExpanded }
            XCTAssertTrue(pinned)

            controller.metricHoverChanged(.week, hovering: true)
            XCTAssertEqual(controller.hoveredMetric, .week)
            controller.metricHoverChanged(.week, hovering: false)
            XCTAssertNil(controller.hoveredMetric)
            XCTAssertTrue(controller.isExpanded)

            controller.metricHoverChanged(.month, hovering: true)
            XCTAssertEqual(controller.hoveredMetric, .month)
            controller.hoverChanged(false)
            XCTAssertNil(controller.hoveredMetric)
            XCTAssertTrue(controller.isExpanded)
            XCTAssertTrue(controller.preferences.keepDetailsOpen)
        }
    }

    @MainActor
    func testHidingTheWidgetClearsHoverAndCancelsDeferredSelection() async throws {
        try await withController { controller in
            controller.metricHoverChanged(.month, hovering: true)
            XCTAssertEqual(controller.hoveredMetric, .month)

            controller.hideWidget()
            XCTAssertNil(controller.hoveredMetric)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertNil(controller.hoveredMetric)
            XCTAssertNil(controller.selectedMetric)
            XCTAssertFalse(controller.isExpanded)
        }
    }

    @MainActor
    func testInitialHoverAndReopeningStartAtTheRequestedRow() async throws {
        try await withController { controller in
            XCTAssertFalse(controller.isExpanded)
            XCTAssertNil(controller.selectedMetric)

            controller.metricHoverChanged(.month, hovering: true)
            let opened = try await eventually {
                controller.isExpanded && controller.selectedMetric == .month
            }
            XCTAssertTrue(opened)
            XCTAssertEqual(controller.selectionPosition, 1)

            controller.hoverChanged(false)
            let closed = try await eventually { !controller.isExpanded }
            XCTAssertTrue(closed)

            controller.metricHoverChanged(.year, hovering: true)
            let reopened = try await eventually {
                controller.isExpanded && controller.selectedMetric == .year
            }
            XCTAssertTrue(reopened)
            // Opening directly on the third ring must not travel from the
            // previously selected ring before it displays the new details.
            XCTAssertEqual(controller.selectionPosition, 2)
        }
    }

    @MainActor
    func testExpandedSelectionMovesThroughIntermediatePositions() async throws {
        try requireMotion()
        try await withController { controller in
            try await openFirstRow(controller)
            var positions: [CGFloat] = []
            let observation = controller.$selectionPosition.dropFirst().sink {
                positions.append($0)
            }
            defer { observation.cancel() }

            controller.metricHoverChanged(.year, hovering: true)
            let arrived = try await eventually {
                controller.selectedMetric == .year && controller.selectionPosition == 2
            }

            XCTAssertTrue(arrived)
            XCTAssertTrue(controller.isExpanded)
            XCTAssertTrue(positions.contains { $0 > 0 && $0 < 2 }, "Changing rings must animate instead of jumping.")
            XCTAssertTrue(positions.allSatisfy { $0 >= 0 && $0 <= 2 }, "Selection must stay within the two target rows.")
            for (previous, next) in zip(positions, positions.dropFirst()) {
                XCTAssertGreaterThanOrEqual(next, previous)
            }
        }
    }

    @MainActor
    func testRetargetingUsesTheCurrentPositionAndFinishesAtTheLatestRow() async throws {
        try requireMotion()
        try await withController { controller in
            try await openFirstRow(controller)
            var requestedRetarget = false
            var positionAtRetarget: CGFloat?
            var retargetedPositions: [CGFloat] = []
            let selectionObservation = controller.$selectedMetric.dropFirst().sink { metric in
                if metric == .month {
                    positionAtRetarget = controller.selectionPosition
                }
            }
            let positionObservation = controller.$selectionPosition.dropFirst().sink { position in
                if controller.selectedMetric == .month {
                    retargetedPositions.append(position)
                }
                if !requestedRetarget, controller.selectedMetric == .year, position > 0, position < 2 {
                    requestedRetarget = true
                    // Simulate another ring hover during movement, without
                    // relying on a sleep landing on a particular frame.
                    controller.metricHoverChanged(.month, hovering: true)
                }
            }
            defer {
                selectionObservation.cancel()
                positionObservation.cancel()
            }

            controller.metricHoverChanged(.year, hovering: true)
            let arrived = try await eventually {
                controller.selectedMetric == .month && controller.selectionPosition == 1
            }

            XCTAssertTrue(arrived)
            XCTAssertTrue(requestedRetarget)
            let origin = try XCTUnwrap(positionAtRetarget)
            XCTAssertGreaterThan(origin, 0)
            XCTAssertLessThanOrEqual(origin, 2)
            let lowerBound = min(origin, 1)
            let upperBound = max(origin, 1)
            XCTAssertFalse(retargetedPositions.isEmpty)
            XCTAssertTrue(retargetedPositions.allSatisfy { $0 >= lowerBound && $0 <= upperBound })
            // The canceled movement must not later overwrite the new target.
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(controller.selectedMetric, .month)
            XCTAssertEqual(controller.selectionPosition, 1)
        }
    }

    @MainActor
    func testCloseDetailsCancelsADeferredHover() async throws {
        try await withController { controller in
            controller.metricHoverChanged(.year, hovering: true)
            controller.closeDetails()
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertFalse(controller.isExpanded)
            XCTAssertNil(controller.selectedMetric)

            controller.hoverChanged(false)
            try await openFirstRow(controller)
            controller.metricHoverChanged(.year, hovering: true)
            controller.closeDetails()
            try await Task.sleep(for: .milliseconds(300))

            XCTAssertFalse(controller.isExpanded)
            XCTAssertEqual(controller.selectedMetric, .week)
            XCTAssertEqual(controller.selectionPosition, 0)
        }
    }

    @MainActor
    func testCloseDetailsCancelsMovementAndLeavesTheSelectionSettled() async throws {
        try requireMotion()
        try await withController { controller in
            try await openFirstRow(controller)
            controller.metricHoverChanged(.year, hovering: true)
            let moving = try await eventually {
                controller.selectedMetric == .year && controller.selectionPosition > 0 && controller.selectionPosition < 2
            }
            XCTAssertTrue(moving)

            controller.closeDetails()
            XCTAssertFalse(controller.isExpanded)
            XCTAssertEqual(controller.selectionPosition, 2)
            var laterPositions: [CGFloat] = []
            let observation = controller.$selectionPosition.dropFirst().sink {
                laterPositions.append($0)
            }
            defer { observation.cancel() }

            try await Task.sleep(for: .milliseconds(300))
            XCTAssertFalse(controller.isExpanded)
            XCTAssertEqual(controller.selectedMetric, .year)
            XCTAssertEqual(controller.selectionPosition, 2)
            XCTAssertTrue(laterPositions.isEmpty, "Canceled movement must not publish more positions after closing.")
        }
    }

    @MainActor
    func testAdditionalSideRowsCanBeSelectedAndSurviveReordering() async throws {
        var profile = UserProfile.initial
        profile.dashboardMetrics = [.week, .month, .year, .healthyLife, .customLife, .activity, .workday, .study]
        try await withController(profile: profile) { controller in
            XCTAssertEqual(controller.activeMetrics.count, 8)
            controller.metricHoverChanged(.study, hovering: true)
            let opened = try await eventually {
                controller.isExpanded && controller.selectedMetric == .study
            }
            XCTAssertTrue(opened)
            XCTAssertEqual(controller.selectionPosition, 7)

            controller.preferences.keepDetailsOpen = true
            controller.store.update { $0.dashboardMetrics = [.study, .week, .month, .year, .healthyLife, .customLife, .activity, .workday] }
            let reordered = try await eventually { controller.selectionPosition == 0 }
            XCTAssertTrue(reordered)
            XCTAssertEqual(controller.selectedMetric, .study)
            XCTAssertTrue(controller.isExpanded)
        }
    }

    @MainActor
    func testRemovingSelectedExtraRowReconcilesToTheFirstRemainingMetric() async throws {
        var profile = UserProfile.initial
        profile.dashboardMetrics = [.week, .month, .year, .healthyLife]
        try await withController(profile: profile) { controller in
            controller.metricHoverChanged(.healthyLife, hovering: true)
            let opened = try await eventually { controller.selectedMetric == .healthyLife }
            XCTAssertTrue(opened)
            XCTAssertEqual(controller.selectionPosition, 3)

            controller.store.update { $0.dashboardMetrics = [.week, .month, .year] }
            let reconciled = try await eventually {
                controller.selectedMetric == .week && controller.selectionPosition == 0
            }
            XCTAssertTrue(reconciled)
            XCTAssertEqual(controller.activeMetrics, [.week, .month, .year])
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(controller.selectedMetric, .week)
            XCTAssertEqual(controller.selectionPosition, 0)
        }
    }

    @MainActor
    func testProfileChangeCancelsHoverForARemovedRow() async throws {
        var profile = UserProfile.initial
        profile.dashboardMetrics = [.week, .month, .year, .healthyLife]
        try await withController(profile: profile) { controller in
            controller.metricHoverChanged(.healthyLife, hovering: true)
            XCTAssertEqual(controller.hoveredMetric, .healthyLife)
            controller.store.update { $0.dashboardMetrics = [.week, .month, .year] }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertNil(controller.hoveredMetric)
            XCTAssertFalse(controller.isExpanded)
            XCTAssertEqual(controller.selectedMetric, .week)
            XCTAssertEqual(controller.selectionPosition, 0)

            // A late SwiftUI hover callback for the removed view is also ignored.
            controller.metricHoverChanged(.healthyLife, hovering: true)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertNil(controller.hoveredMetric)
            XCTAssertFalse(controller.isExpanded)
            XCTAssertEqual(controller.selectedMetric, .week)
        }
    }

    @MainActor
    func testTopPlacementReconcilesAnExtraSelectionAndKeepsOnlyTheFirstThree() async throws {
        var profile = UserProfile.initial
        profile.dashboardMetrics = [.week, .month, .year, .healthyLife]
        try await withController(profile: profile) { controller in
            controller.metricHoverChanged(.healthyLife, hovering: true)
            let opened = try await eventually { controller.selectedMetric == .healthyLife }
            XCTAssertTrue(opened)
            controller.preferences.keepDetailsOpen = true
            controller.preferences.edge = .top

            let reconciled = try await eventually {
                controller.selectedMetric == .week && controller.selectionPosition == 0
            }
            XCTAssertTrue(reconciled)
            XCTAssertEqual(controller.activeMetrics, [.week, .month, .year])
            XCTAssertTrue(controller.isExpanded)

            controller.preferences.edge = .right
            let restored = try await eventually { controller.activeMetrics.count == 4 }
            XCTAssertTrue(restored)
            // Allow queued preference delivery to settle before the next hover.
            try await Task.sleep(for: .milliseconds(20))
            controller.metricHoverChanged(.healthyLife, hovering: true)
            let selectedAgain = try await eventually {
                controller.selectedMetric == .healthyLife && controller.selectionPosition == 3
            }
            XCTAssertTrue(selectedAgain)
        }
    }

    @MainActor
    func testSwitchingToTopCancelsADeferredExtraRowHover() async throws {
        var profile = UserProfile.initial
        profile.dashboardMetrics = [.week, .month, .year, .healthyLife]
        try await withController(profile: profile) { controller in
            controller.metricHoverChanged(.healthyLife, hovering: true)
            XCTAssertEqual(controller.hoveredMetric, .healthyLife)
            controller.preferences.edge = .top
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertNil(controller.hoveredMetric)
            XCTAssertFalse(controller.isExpanded)
            XCTAssertEqual(controller.activeMetrics, [.week, .month, .year])
            XCTAssertEqual(controller.selectedMetric, .week)
            XCTAssertEqual(controller.selectionPosition, 0)
        }
    }

    @MainActor
    func testProfileAndPlacementEditsApplyTheirCommittedValuesOnce() async throws {
        try await withController { controller in
            var updates = 0
            let observation = controller.$displays.dropFirst().sink { _ in updates += 1 }
            defer { observation.cancel() }

            controller.preferences.edge = .top
            controller.preferences.scale = 1.25
            controller.preferences.keepDetailsOpen = true
            controller.store.setDashboardMetric(.month, at: 0)
            XCTAssertEqual(updates, 0)
            await drainEditNotifications()
            XCTAssertEqual(updates, 1)
            XCTAssertEqual(controller.activeMetrics.first, .month)
            XCTAssertEqual(controller.selectedMetric, .month)
            XCTAssertTrue(controller.isExpanded)

            controller.preferences.keepDetailsOpen = false
            await drainEditNotifications()
            XCTAssertEqual(updates, 2)
            XCTAssertFalse(controller.isExpanded)
        }
    }

    @MainActor
    func testImmediateControlsConsumeTheirEditsWithoutDroppingNewerChanges() async throws {
        try await withController { controller in
            var updates = 0
            let observation = controller.$displays.dropFirst().sink { _ in updates += 1 }
            defer { observation.cancel() }

            controller.resetPreferences()
            XCTAssertEqual(updates, 1)
            await drainEditNotifications()
            XCTAssertEqual(updates, 1)
            XCTAssertEqual(controller.preferences.edge, .right)

            controller.hideWidget()
            XCTAssertEqual(updates, 2)
            XCTAssertFalse(controller.showsEdgeWidget)
            controller.showWidget()
            XCTAssertEqual(updates, 3)
            XCTAssertTrue(controller.showsEdgeWidget)
            controller.recenter()
            XCTAssertEqual(updates, 4)
            controller.preferences.edge = .left
            controller.preferences.keepDetailsOpen = true
            await drainEditNotifications()
            XCTAssertEqual(updates, 5)
            XCTAssertTrue(controller.isExpanded)
            XCTAssertEqual(controller.selectedMetric, controller.activeMetrics.first)
        }
    }

    @MainActor
    private func drainEditNotifications() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor
    private func withController(profile: UserProfile = .initial,
                                edge: MacWidgetEdge = .left,
                                _ body: @MainActor (MacWidgetController) async throws -> Void) async throws {
        let suiteName = "com.hinoshiba.daysyet.mac.selection.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let preferences = MacWidgetPreferences(defaults: defaults)
        preferences.edge = edge
        // Inject both reads and writes, and never start a panel or reset the
        // repository: these tests cannot modify the user's saved profile.
        let store = ProfileStore(profile: profile, saveProfile: { _ in })
        let controller = MacWidgetController(store: store, preferences: preferences)
        defer {
            controller.closeDetails()
            defaults.removePersistentDomain(forName: suiteName)
        }
        try await body(controller)
    }

    @MainActor
    private func openFirstRow(_ controller: MacWidgetController) async throws {
        controller.metricHoverChanged(.week, hovering: true)
        let opened = try await eventually {
            controller.isExpanded && controller.selectedMetric == .week
        }
        XCTAssertTrue(opened)
        XCTAssertEqual(controller.selectionPosition, 0)
    }

    @MainActor
    private func eventually(_ condition: @MainActor () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    @MainActor
    private func requireMotion() throws {
        // Respect the machine's accessibility preference instead of changing
        // it just to exercise interpolation. State/cancellation tests still run.
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "Interpolation is intentionally disabled while Reduce Motion is enabled.")
    }
}


final class MacSideHoverPresentationTests: XCTestCase {
    func testEveryEnterAndExitFrameUsesOneProgressForTheCircleAndDetails() {
        let scales: [CGFloat] = [1.1, 1.35, 1.8]
        for scale in scales {
            let closed = MacSideHoverPresentation()
            let open = MacSideHoverPresentation(magnifications: [.month: scale], expansion: 1)
            for (origin, target) in [(closed, open), (open, closed)] {
                for progress in stride(from: 0.0, through: 1, by: 0.05) {
                    let frame = origin.interpolated(to: target, progress: progress)
                    XCTAssertEqual(((frame.magnifications[.month] ?? 1) - 1) / (scale - 1),
                                   frame.expansion, accuracy: 0.000001)
                }
                XCTAssertEqual(origin.interpolated(to: target, progress: 1), target)
            }
        }
    }

    func testInterruptedExitAndReentryContinueFromTheVisiblePresentation() {
        let closed = MacSideHoverPresentation()
        let open = MacSideHoverPresentation(magnifications: [.month: 1.8], expansion: 1)
        let entering = closed.interpolated(to: open, progress: 0.15)
        let exiting = entering.interpolated(to: closed, progress: 0.2)
        XCTAssertEqual(entering.interpolated(to: closed, progress: 0), entering)
        XCTAssertEqual(exiting.interpolated(to: open, progress: 0), exiting)
        for progress in stride(from: 0.0, through: 1, by: 0.05) {
            let frame = exiting.interpolated(to: open, progress: progress)
            XCTAssertEqual(((frame.magnifications[.month] ?? 1) - 1) / 0.8,
                           frame.expansion, accuracy: 0.000001)
            XCTAssertGreaterThanOrEqual(frame.expansion, exiting.expansion)
        }
    }

    func testFixedCanvasAcceptsOnlyTheVisibleContourThroughoutExit() {
        for edge in [MacWidgetEdge.left, .right] {
            for scale in [0.8, 1.0, 1.5] {
                for detailScale in [1.0, 1.5] {
                    let canvas = MacWidgetPlacement.frame(in: CGRect(x: 0, y: 0, width: 1200, height: 900),
                        edge: edge, position: 0.5, expanded: true, scale: scale,
                        hoverScale: 1.8, detailScale: detailScale)
                    for progress in stride(from: 0.0, through: 1, by: 0.1) {
                        let frame = MacSideHoverPresentation(magnifications: [.month: 1.8], expansion: 1)
                            .interpolated(to: MacSideHoverPresentation(), progress: progress)
                        let ring = MacWidgetPlacement.sideRingFrame(in: canvas.size, edge: edge,
                            index: 1, scale: scale, magnification: frame.magnifications[.month] ?? 1)
                        XCTAssertTrue(MacWidgetSurface.contains(CGPoint(x: ring.midX, y: ring.midY),
                            in: canvas.size, edge: edge, selectedIndex: 1, scale: scale,
                            hoverScale: 1.8, detailScale: detailScale, magnifications: [1: frame.magnifications[.month] ?? 1],
                            sideExpansion: frame.expansion))
                        // The unused canvas far from the visible detail must pass clicks through.
                        let blank = CGPoint(x: edge == .left ? canvas.width - 1 : 1, y: 2)
                        XCTAssertFalse(MacWidgetSurface.contains(blank, in: canvas.size, edge: edge,
                            selectedIndex: 1, scale: scale, hoverScale: 1.8, detailScale: detailScale,
                            magnifications: [1: frame.magnifications[.month] ?? 1], sideExpansion: frame.expansion))
                    }
                    let detail = MacWidgetPlacement.sideDetailFrame(in: canvas.size, edge: edge,
                        selectedIndex: 1, scale: scale, hoverScale: 1.8, detailScale: detailScale)
                    let center = CGPoint(x: detail.midX, y: detail.midY)
                    XCTAssertTrue(MacWidgetSurface.contains(center, in: canvas.size, edge: edge,
                        selectedIndex: 1, scale: scale, hoverScale: 1.8, detailScale: detailScale, sideExpansion: 1))
                    XCTAssertFalse(MacWidgetSurface.contains(center, in: canvas.size, edge: edge,
                        selectedIndex: 1, scale: scale, hoverScale: 1.8, detailScale: detailScale, sideExpansion: 0),
                        "A closed widget must not intercept clicks in its transparent detail canvas.")
                }
            }
        }
    }

    @MainActor
    func testControllerKeepsExitFramesSynchronizedAndCanReenterClosingDetails() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "Interpolation is intentionally disabled while Reduce Motion is enabled.")
        for edge in [MacWidgetEdge.left, .right] {
            try await withController(edge: edge) { controller in
                controller.sideHoverChanged(inside: true, metric: .month)
                try await assertEventually { controller.sideHoverPresentation.expansion == 1 }
                var exitFrames = 0
                let observation = controller.$sideHoverPresentation.dropFirst().sink { frame in
                    guard controller.hoveredMetric == nil, frame.expansion > 0, frame.expansion < 1 else { return }
                    exitFrames += 1
                    XCTAssertEqual(((frame.magnifications[.month] ?? 1) - 1) / 0.8,
                                   frame.expansion, accuracy: 0.000001)
                }
                defer { observation.cancel() }
                controller.sideHoverChanged(inside: false, metric: nil)
                XCTAssertFalse(controller.isExpanded)
                try await assertEventually { exitFrames > 0 }
                // Returning to the still-visible details reverses the current
                // presentation instead of waiting for a circle hover callback.
                let previous = controller.sideHoverPresentation
                controller.sideHoverChanged(inside: true, metric: nil)
                XCTAssertTrue(controller.isExpanded)
                XCTAssertEqual(controller.hoveredMetric, .month)
                XCTAssertEqual(controller.sideHoverPresentation, previous)
                try await assertEventually { controller.sideHoverPresentation.expansion == 1 }
                controller.sideHoverChanged(inside: false, metric: nil)
                try await assertEventually { controller.sideHoverPresentation == MacSideHoverPresentation() }
                XCTAssertGreaterThan(exitFrames, 0)
            }
        }
    }

    @MainActor
    func testReduceMotionSettlesCircleAndDetailsTogetherIncludingPinnedExit() async throws {
        for edge in [MacWidgetEdge.left, .right] {
            for pinned in [false, true] {
                try await withController(edge: edge, reducesMotion: { true }) { controller in
                    controller.preferences.keepDetailsOpen = pinned
                    controller.showWidget()
                    controller.sideHoverChanged(inside: true, metric: .month)
                    XCTAssertEqual(controller.sideHoverPresentation,
                                   MacSideHoverPresentation(magnifications: [.month: 1.8], expansion: 1))
                    controller.sideHoverChanged(inside: true, metric: nil)
                    XCTAssertEqual(controller.hoveredMetric, .month)
                    controller.sideHoverChanged(inside: false, metric: nil)
                    XCTAssertEqual(controller.sideHoverPresentation,
                                   MacSideHoverPresentation(expansion: pinned ? 1 : 0))
                    XCTAssertEqual(controller.isExpanded, pinned)
                }
            }
        }
    }

    @MainActor
    private func withController(edge: MacWidgetEdge, reducesMotion: @escaping () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }, _ body: @MainActor (MacWidgetController) async throws -> Void) async throws {
        let suiteName = "com.hinoshiba.daysyet.mac.hover.presentation.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let preferences = MacWidgetPreferences(defaults: defaults)
        preferences.edge = edge
        preferences.magnifiesOnHover = true
        preferences.hoverScale = 1.8
        let controller = MacWidgetController(store: ProfileStore(profile: .initial, saveProfile: { _ in }),
                                             preferences: preferences, reducesMotion: reducesMotion)
        // Drain queued preference notifications before observing animated frames.
        controller.showWidget()
        await Task.yield()
        await Task.yield()
        defer {
            controller.closeDetails()
            defaults.removePersistentDomain(forName: suiteName)
        }
        try await body(controller)
    }

    @MainActor
    private func assertEventually(file: StaticString = #filePath, line: UInt = #line,
                                  _ condition: @MainActor () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }
}
