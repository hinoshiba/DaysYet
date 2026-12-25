import AppKit
import SwiftUI

@MainActor
final class MacDockTileProcessHost {
    private var tiles: [MetricKind: MacDockTileProcess] = [:]
    private let action: (MacDockTileAction) -> Void
    private let failed: () -> Void
    private let cleanup: MacDockRegistrationCleanup
    private let cleanupFailed: () -> Void

    init(action: @escaping (MacDockTileAction) -> Void, failed: @escaping () -> Void,
         cleanupFailed: @escaping () -> Void = {}, cleanup: MacDockRegistrationCleanup? = nil) {
        self.action = action
        self.failed = failed
        self.cleanupFailed = cleanupFailed
        self.cleanup = cleanup ?? .system()
    }

    func update(_ presentations: [MacSystemDockPresentation]) throws {
        if tiles.isEmpty, cleanup.run() == .failed { throw CocoaError(.fileWriteUnknown) }
        let kinds = Set(presentations.map { $0.snapshot.kind })
        for kind in Array(tiles.keys) where !kinds.contains(kind) {
            tiles.removeValue(forKey: kind)?.stop()
        }
        for presentation in presentations {
            let kind = presentation.snapshot.kind
            let tile: MacDockTileProcess
            if let existing = tiles[kind] {
                tile = existing
            } else {
                let bundle = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/DaysYetDock_\(kind.rawValue).app")
                guard let executable = Bundle(url: bundle)?.executableURL else { throw CocoaError(.fileNoSuchFile) }
                tile = try MacDockTileProcess(executable: executable, action: action, failed: failed)
                tiles[kind] = tile
            }
            try tile.update(presentation)
        }
    }

    func stop() {
        for tile in tiles.values { tile.stop() }
        tiles.removeAll()
        removeStaleRegistrations()
    }

    func waitForDisplay() async -> Bool {
        let expected = Set(tiles.keys)
        guard !expected.isEmpty else { return false }
        return await Self.waitForDisplay(
            isAvailable: { Set(self.tiles.keys) == expected },
            isCurrent: { self.tiles.values.allSatisfy(\.displayIsCurrent) })
    }

    /// Keep the wait bounded even if another refresh supersedes an acknowledged image.
    static func waitForDisplay(
        isAvailable: () -> Bool,
        isCurrent: () -> Bool,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async -> Bool {
        let deadline = now() + 0.5
        while !Task.isCancelled, isAvailable() {
            if isCurrent() {
                // Give the already-submitted tile contents one display update.
                do { try await sleep(.milliseconds(32)) } catch { return false }
                guard !Task.isCancelled, isAvailable() else { return false }
                if isCurrent() { return true }
                // A refresh during that display update needs its own receipt;
                // it must not fail an otherwise healthy wait before its deadline.
            }
            guard now() < deadline else { return false }
            do { try await sleep(.milliseconds(10)) } catch { return false }
        }
        return false
    }

    func removeStaleRegistrations() {
        if cleanup.run() == .failed { cleanupFailed() }
    }
}

@MainActor
enum MacDockTileImageRenderer {
    private static let scale: CGFloat = 2
    private static var transparentPNG: Data?

    static func png(for presentation: MacSystemDockPresentation) throws -> Data {
        // Only the empty bitmap is shared. Each update still carries its own
        // titles, accessibility label and display revision through the pipe.
        if presentation.opacity <= 0, let transparentPNG { return transparentPNG }
        let pixels = try image(for: presentation)
        guard let data = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if presentation.opacity <= 0 { transparentPNG = data }
        return data
    }

    static func image(for presentation: MacSystemDockPresentation) throws -> CGImage {
        // Landing hides the native tiles. Do not lay out the statistics just
        // to discard them when producing a fully transparent image.
        if presentation.opacity <= 0 {
            let side = Int(MacSystemDockTileView.side * scale)
            return try bitmap(width: side, height: side) { _, _ in }
        }
        var opaquePresentation = presentation
        opaquePresentation.opacity = 1
        let renderer = ImageRenderer(content: MacSystemDockTileView(presentation: opaquePresentation))
        renderer.scale = scale
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        guard presentation.opacity < 1 else { return image }

        // Fade the whole bitmap so the helper's PNG round trip preserves
        // the opacity of the ring, text and background together.
        return try bitmap(width: image.width, height: image.height) { context, bounds in
            context.setAlpha(presentation.opacity)
            context.draw(image, in: bounds)
        }
    }

    private static func bitmap(width: Int, height: Int, draw: (CGContext, CGRect) -> Void) throws -> CGImage {
        guard let context = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.clear(bounds)
        draw(context, bounds)
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }
}

@MainActor
private final class MacDockTileProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var replies = MacDockTileLineReader(limit: 4096)
    private var stopped = false
    private var displayState = MacDockTileDisplayState()
    var displayIsCurrent: Bool { !stopped && process.isRunning && displayState.isCurrent }
    private let action: (MacDockTileAction) -> Void
    private let failed: () -> Void

    init(executable: URL, action: @escaping (MacDockTileAction) -> Void, failed: @escaping () -> Void) throws {
        self.action = action
        self.failed = failed
        process.executableURL = executable
        process.arguments = ["--daysyet-dock-tile"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { [weak self] in self?.receive(data) }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                self.failed()
            }
        }
        do {
            try process.run()
        } catch {
            stop()
            throw error
        }
        // The parent must not retain its own copy of the child's pipe ends.
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
    }

    func update(_ presentation: MacSystemDockPresentation) throws {
        let data = try MacDockTileImageRenderer.png(for: presentation)
        let message = MacDockTileMessage(image: data,
            title: "\(presentation.snapshot.title) — \(presentation.snapshot.percentageText)",
            accessibilityLabel: presentation.snapshot.accessibilitySummary,
            groupTitle: L10n.text("グループを開く", "Open group"),
            settingsTitle: L10n.text("DaysYetの設定…", "DaysYet Settings…"),
            returnTitle: L10n.text("画面の端に戻す", "Return to screen edge"),
            quitTitle: L10n.text("DaysYetを終了", "Quit DaysYet"),
            displayRevision: displayState.nextRevision())
        var encoded = try JSONEncoder().encode(message)
        encoded.append(10)
        try input.fileHandleForWriting.write(contentsOf: encoded)
    }

    private func receive(_ data: Data) {
        guard !stopped, !data.isEmpty else { return }
        var unread = data
        do {
            // An action such as returnToEdge can synchronously stop this helper.
            while !stopped, let bytes = try replies.next(from: &unread) {
                guard let line = String(data: bytes, encoding: .utf8) else { continue }
                if !displayState.receive(line), let command = MacDockTileAction(rawValue: line) { action(command) }
            }
        } catch {
            failed()
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        process.terminationHandler = nil
        output.fileHandleForReading.readabilityHandler = nil
        // EOF asks the helper to remove its Dock tile and quit normally.
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        let process = process
        Task {
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning { process.terminate() }
        }
    }
}
