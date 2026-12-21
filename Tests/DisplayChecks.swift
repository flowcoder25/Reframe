#if UI_CHECK
import SwiftUI

@main @MainActor
enum DisplayChecks {
    private static func waitForCallback(_ received: () -> Bool, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !received() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(received(), "Line \(line): display trial callback timed out")
    }

    static func main() async throws {
        let headless = ProcessInfo.processInfo.environment["REFRAME_HEADLESS"] == "1"
        if !headless { _ = NSApplication.shared }
        let big = DisplayMode(resolution: .init(width: 2560, height: 1440, pixelsWide: 5120, pixelsHigh: 2880),
                              rate: 100, number: 1)
        let small = DisplayMode(resolution: .init(width: 1512, height: 982, pixelsWide: 3024, pixelsHigh: 1964),
                                rate: 120, number: 2)
        let low = DisplayMode(resolution: .init(width: 2560, height: 1440, pixelsWide: 2560, pixelsHigh: 1440),
                              rate: 59.94, number: 3)
        let duplicate = DisplayMode(resolution: big.resolution, rate: 100, number: 4)
        let slow = DisplayMode(resolution: big.resolution, rate: 60, number: 5)
        func panel(_ n: UInt32, _ x: Int, _ y: Int, _ mode: DisplayMode) -> DisplayPanel {
            DisplayPanel(id: String(n), number: n, name: n == 3 ? "MacBook Pro" : "Studio Display",
                         modes: [duplicate, small, low, slow, big], mode: mode, origin: CGPoint(x: x, y: y))
        }
        let before = DisplayPlan(panels: [panel(1, 0, 0, big), panel(2, -2560, 0, big), panel(3, 2560, 458, small)])
        precondition(before.valid && before.panels[0].resolutions.count == 3)
        precondition(before.panels[0].options(for: big.resolution) == [big, slow])
        precondition(big.resolution.highDensity && !low.resolution.highDensity)
        var next = before
        next.change(0, to: small)
        precondition(next.valid && next.panels[2].origin == CGPoint(x: 1512, y: 0))
        next.change(1, to: small)
        precondition(next.valid && next.panels[1].origin.x == -1512)
        next.makeMain(1)
        precondition(next.valid && next.panels[0].origin.x == 1512)
        for side in DisplayPlan.Side.allCases {
            var pair = DisplayPlan(panels: Array(before.panels.prefix(2)))
            pair.place(0, side, of: 1)
            precondition(pair.valid && pair.panels[0].origin == .zero)
        }
        var invalid = before
        invalid.place(1, .right, of: 0)
        precondition(!invalid.valid)
        invalid.panels[1].origin = CGPoint(x: -2560, y: -1440)
        precondition(!invalid.valid)
        invalid.panels[1].origin = CGPoint(x: -2561, y: 0)
        precondition(!invalid.valid)
        let data = try JSONEncoder().encode(next.settings)
        let decoded = try JSONDecoder().decode(DisplayPlan.Preset.self, from: data)
        let loaded = try before.loading(decoded)
        precondition(loaded.settings == next.settings)
        var unsupported = decoded
        unsupported["1"] = .init(mode: DisplayMode(resolution: big.resolution, rate: 999, number: 6), origin: .zero)
        precondition((try? before.loading(unsupported)) == nil)
        var live = before
        var scopes: [Bool] = []
        var reject = false
        let write: DisplayTrial.Write = { old, plan, session in
            precondition(live.settings == old.settings)
            scopes.append(session)
            if session && reject { throw DisplayFailure.rejected }
            live = plan
        }
        // Manual confirmation must not race a short expiration on a busy runner.
        let trial = DisplayTrial(read: { live }, write: write)
        func start() throws {
            try trial.preview(from: before, to: next) { _ in fatalError("Unexpected expiration") }
        }
        try start()
        try trial.finish(keep: false)
        precondition(scopes == [false, false] && live.settings == before.settings)
        try start()
        try trial.finish(keep: true)
        precondition(scopes.suffix(2) == [false, true] && live.settings == next.settings)
        live = before
        reject = true
        try start()
        do { try trial.finish(keep: true); fatalError("Unexpected commit") } catch DisplayFailure.rejected {}
        precondition(live.settings == before.settings)
        reject = false
        try start()
        live.panels.removeLast()
        let count = scopes.count
        do { try trial.finish(keep: true); fatalError("Disconnected display") } catch DisplayFailure.stale {}
        do { try start(); fatalError("Stale preview") } catch DisplayFailure.stale {}
        precondition(scopes.count == count)
        live = before
        var expired = false
        let expiring = DisplayTrial(read: { live }, write: write, duration: .milliseconds(25))
        try expiring.preview(from: before, to: next) { error in expired = error == nil }
        try await waitForCallback { expired }
        precondition(expired && !expiring.active && live.settings == before.settings)
        var failures = 0
        var callbacks = 0
        var reads = 0
        var temporaryInvalid = false
        var writes = 0
        let flaky = DisplayTrial(read: {
            reads += 1
            if failures > 0 {
                failures -= 1
                throw DisplayFailure.unavailable
            }
            if temporaryInvalid {
                temporaryInvalid = false
                return invalid
            }
            return live
        }, write: { old, plan, session in
            precondition(!session && old.settings == live.settings)
            live = plan
            writes += 1
        }, duration: .milliseconds(35))
        for keep in [true, false] {
            let previous = callbacks
            try flaky.preview(from: before, to: next) { error in
                precondition(error == nil)
                callbacks += 1
            }
            failures = 1
            do { try flaky.finish(keep: keep); fatalError("Invalid snapshot") } catch DisplayFailure.rollback {}
            precondition(flaky.active && live.settings == next.settings)
            let startReads = reads
            failures = 1
            try await waitForCallback { callbacks > previous }
            // One failed expiry read, one valid snapshot and one read-back.
            precondition(reads - startReads == 3 && callbacks == previous + 1)
            precondition(!flaky.active && live.settings == before.settings)
        }
        try flaky.preview(from: before, to: next) { _ in fatalError("Canceled timeout") }
        temporaryInvalid = true
        do { try flaky.finish(keep: false); fatalError("Invalid layout") } catch DisplayFailure.rollback {}
        precondition(flaky.active)
        try flaky.finish(keep: false)
        precondition(!flaky.active && live.settings == before.settings)
        try flaky.preview(from: before, to: next) { _ in fatalError("External change") }
        let externalWrites = writes
        live.makeMain(2)
        do { try flaky.finish(keep: false); fatalError("External change") } catch DisplayFailure.stale {}
        precondition(!flaky.active && writes == externalWrites)
        live = before
        try await Task.sleep(for: .milliseconds(75))
        precondition(callbacks == 2)
        let overdue = DisplayTrial(read: { live }, write: { _, plan, session in
            precondition(!session)
            live = plan
        }, duration: .zero)
        try overdue.preview(from: before, to: next) { _ in fatalError("Unexpected timer") }
        do { try overdue.finish(keep: true); fatalError("Expired commit") } catch DisplayFailure.expired {}
        precondition(live.settings == before.settings)
        let adjusted = DisplayTrial(read: { live }, write: { _, plan, session in
            precondition(!session)
            live = plan
            if plan.settings == next.settings { live.makeMain(2) }
        })
        do {
            try adjusted.preview(from: before, to: next) { _ in fatalError("Unexpected timer") }
            fatalError("Unexpected adjustment")
        } catch DisplayFailure.adjusted {}
        precondition(live.settings == before.settings && !adjusted.active)
        let changedSession = DisplayTrial(read: { live }, write: { _, plan, session in
            live = plan
            if session && plan.settings == next.settings { live.makeMain(2) }
        })
        try changedSession.preview(from: before, to: next) { _ in fatalError("Unexpected timer") }
        do { try changedSession.finish(keep: true); fatalError("Session mismatch") } catch DisplayFailure.adjusted {}
        precondition(live.settings == before.settings)
        print("Display plan, presets, trial rollback, confirmation and disconnect passed.")
        guard !headless else { return }
        let recovery = DisplayEditor(trial: flaky, loadPresets: false)
        recovery.draft = next
        recovery.preview()
        failures = 1
        recovery.finish(keep: true)
        precondition(recovery.deadline != nil && flaky.active && !recovery.message.isEmpty)
        failures = 1
        recovery.cancelPreview()
        precondition(recovery.deadline == nil && !flaky.active && live.settings == before.settings)
        let editor = DisplayEditor(trial: trial, loadPresets: false)
        editor.presets = ["Sample": decoded]
        editor.load("Sample")
        precondition(editor.changed && live.settings == before.settings)
        editor.preview()
        precondition(trial.active)
        editor.cancelPreview()
        precondition(!trial.active && live.settings == before.settings)
        live.panels.removeLast()
        editor.checkForChanges()
        precondition(editor.draft.panels.count == 2)
        live = before
        editor.checkForChanges()
        precondition(editor.draft.panels.count == 3)
        editor.message = ""
        let host = NSHostingView(rootView: DisplaySettings(editor: editor)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.setFrameSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        precondition(host.frame.width == 534 && host.frame.height < 550)
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: ".build/display-settings.png"))
        print("Close/quit rollback handler and offscreen UI passed.")
        if CommandLine.arguments.contains("--read-only") {
            let actual = try DisplaySystem.read()
            precondition(actual.valid)
            for panel in actual.panels {
                print(panel.mode.resolution.label, panel.mode.rateLabel, panel.modes.count, "desktop modes")
            }
        }
    }
}
#endif
