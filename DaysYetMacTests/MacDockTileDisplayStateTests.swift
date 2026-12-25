import XCTest
@testable import DaysYetMac

final class MacDockTileDisplayStateTests: XCTestCase {
    func testOnlyTheLatestSubmittedImageCanCompleteTheDisplayBarrier() {
        var state = MacDockTileDisplayState()
        XCTAssertFalse(state.isCurrent)
        let first = state.nextRevision()
        let second = state.nextRevision()
        XCTAssertTrue(state.receive(MacDockTileDisplayState.acknowledgement(first)))
        XCTAssertFalse(state.isCurrent)
        XCTAssertTrue(state.receive(MacDockTileDisplayState.acknowledgement(second)))
        XCTAssertTrue(state.isCurrent)
        XCTAssertTrue(state.receive(MacDockTileDisplayState.acknowledgement(first)))
        XCTAssertTrue(state.isCurrent, "A delayed older receipt must not undo a newer one.")
        _ = state.nextRevision()
        XCTAssertFalse(state.isCurrent, "Refreshing the image must require another receipt.")
    }

    func testMalformedUnknownAndFutureReceiptsCannotCompleteTheBarrier() {
        var state = MacDockTileDisplayState()
        _ = state.nextRevision()
        for line in ["openGroup", "displayed:", "displayed:0", "displayed:2", "displayed:-1",
                     "displayed:+1", "displayed: 1", "displayed:1x", "displayed:18446744073709551616"] {
            XCTAssertFalse(state.receive(line), line)
            XCTAssertFalse(state.isCurrent)
        }
        XCTAssertTrue(state.receive("displayed:1"))
        XCTAssertTrue(state.isCurrent)
    }

    @MainActor
    func testRefreshDuringDisplayUpdateWaitsForItsReceiptBeforeHandingOff() async {
        var state = MacDockTileDisplayState()
        let first = state.nextRevision()
        state.receive(MacDockTileDisplayState.acknowledgement(first))
        var elapsed: TimeInterval = 0
        var sleeps: [Duration] = []
        var refreshedRevision: UInt64?

        let ready = await MacDockTileProcessHost.waitForDisplay(
            isAvailable: { true }, isCurrent: { state.isCurrent }, now: { elapsed },
            sleep: { duration in
                sleeps.append(duration)
                elapsed += self.seconds(duration)
                if sleeps.count == 1 {
                    // The first image was acknowledged, but a new render arrived
                    // before its display-update grace period finished.
                    refreshedRevision = state.nextRevision()
                } else if sleeps.count == 2, let refreshedRevision {
                    state.receive(MacDockTileDisplayState.acknowledgement(refreshedRevision))
                }
            })

        XCTAssertTrue(ready)
        XCTAssertEqual(sleeps, [.milliseconds(32), .milliseconds(10), .milliseconds(32)])
        XCTAssertTrue(state.isCurrent)
    }

    @MainActor
    func testUnacknowledgedRefreshKeepsTheOriginalWaitDeadline() async {
        var state = MacDockTileDisplayState()
        let first = state.nextRevision()
        state.receive(MacDockTileDisplayState.acknowledgement(first))
        var elapsed: TimeInterval = 0
        var refreshed = false

        let ready = await MacDockTileProcessHost.waitForDisplay(
            isAvailable: { true }, isCurrent: { state.isCurrent }, now: { elapsed },
            sleep: { duration in
                elapsed += self.seconds(duration)
                if !refreshed {
                    refreshed = true
                    _ = state.nextRevision()
                }
            })

        XCTAssertFalse(ready)
        XCTAssertGreaterThanOrEqual(elapsed, 0.5)
        XCTAssertLessThan(elapsed, 0.511, "A superseding render must not restart the 500ms deadline.")
    }

    @MainActor
    func testRemovedTilesAndCancelledSleepCannotCompleteTheDisplayWait() async {
        var available = true
        let removed = await MacDockTileProcessHost.waitForDisplay(
            isAvailable: { available }, isCurrent: { true }, now: { 0 },
            sleep: { _ in available = false })
        XCTAssertFalse(removed)

        let cancelled = await MacDockTileProcessHost.waitForDisplay(
            isAvailable: { true }, isCurrent: { true }, now: { 0 },
            sleep: { _ in throw CancellationError() })
        XCTAssertFalse(cancelled)
    }

    private func seconds(_ duration: Duration) -> TimeInterval {
        let components = duration.components
        return TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}

final class MacDockTileLineReaderTests: XCTestCase {
    func testBatchedReceiptsLargerThanTheLineLimitStillConfirmTheLastDisplay() throws {
        var state = MacDockTileDisplayState()
        var replies = MacDockTileLineReader(limit: 4096)
        var unread = Data()
        for _ in 0..<320 {
            let line = MacDockTileDisplayState.acknowledgement(state.nextRevision())
            unread.append(contentsOf: (line + "\n").utf8)
        }
        XCTAssertGreaterThan(unread.count, 4096)
        for revision in 1...320 {
            let line = try XCTUnwrap(replies.next(from: &unread))
            XCTAssertTrue(state.receive(String(decoding: line, as: UTF8.self)))
            XCTAssertEqual(state.displayed, UInt64(revision))
        }
        XCTAssertTrue(state.isCurrent)
        XCTAssertNil(try replies.next(from: &unread))
    }

    func testJSONAndUTF8SurviveEverySplitAndSubsequentMessages() throws {
        let message = MacDockTileMessage(image: Data([0, 10, 255]), title: "今日🌱\nToday",
                                         accessibilityLabel: "進捗", groupTitle: "Open",
                                         settingsTitle: "Settings", returnTitle: "戻す", quitTitle: "Quit")
        let json = try JSONEncoder().encode(message)
        let framed = json + Data([10])
        for split in 0...framed.count {
            var reader = MacDockTileLineReader(limit: framed.count + 1)
            var first = framed.prefix(split)
            var second = framed.dropFirst(split) + framed
            var received = [Data]()
            while let line = try reader.next(from: &first) { received.append(line) }
            while let line = try reader.next(from: &second) { received.append(line) }
            XCTAssertEqual(received, [json, json], "Split at byte \(split)")
        }
    }

    func testStopsBeforeTheNextCommandAndKeepsThePerLineByteLimit() throws {
        var reader = MacDockTileLineReader(limit: 14)
        var commands = Data("returnToEdge\nquit\n".utf8)
        XCTAssertEqual(try reader.next(from: &commands), Data("returnToEdge".utf8))
        XCTAssertEqual(commands, Data("quit\n".utf8))
        for split in 0...13 {
            var bounded = MacDockTileLineReader(limit: 14)
            let oversized = Data("1234567890123\n".utf8)
            var first = oversized.prefix(split)
            var second = oversized.dropFirst(split)
            XCTAssertThrowsError(try {
                _ = try bounded.next(from: &first)
                _ = try bounded.next(from: &second)
            }()) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .fileReadTooLarge)
            }
        }
    }
}
