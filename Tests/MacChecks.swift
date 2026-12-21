import AppKit

@main
struct MacChecks {
    @MainActor static func main() async throws {
        var calls = 0
        let recovered = try DesktopWindow.read {
            calls += 1
            return calls == 1 ? .cannotComplete : .success
        }
        precondition(recovered && calls == 2)
        for status in [AXError.cannotComplete, .failure, .invalidUIElement, .apiDisabled] {
            calls = 0
            do {
                _ = try DesktopWindow.read { calls += 1; return status }
                preconditionFailure("Incomplete collection must abort before saving")
            } catch {
                precondition(calls == ((status == .cannotComplete || status == .failure) ? 2 : 1))
                precondition(error.localizedDescription.contains(status == .apiDisabled ? "권한" : "중단"))
            }
        }
        for status in [AXError.noValue, .attributeUnsupported, .notImplemented] {
            calls = 0
            let result = try DesktopWindow.read { calls += 1; return status }
            precondition(!result && calls == 1)
        }
        print("PASS: bounded AX retry, incomplete collection rejected and unsupported attributes skipped")

        let aboveLeft = CGRect(x: -1100, y: 900, width: 1100, height: 800)
        precondition(MacDesktop.topLeft(aboveLeft, primaryHeight: 900) ==
                     CGRect(x: -1100, y: -800, width: 1100, height: 800))

        let other = aboveLeft.offsetBy(dx: 100, dy: 0)
        let frames = [aboveLeft, other, aboveLeft]
        precondition(DesktopWindow.visibleIndices(frames: frames, visible: [aboveLeft, other]) == [1])
        precondition(DesktopWindow.visibleIndices(frames: frames, visible: frames) == [0, 1, 2])
        precondition(DesktopWindow.visibleIndices(frames: [aboveLeft, aboveLeft.offsetBy(dx: 1, dy: 1)],
                                                  visible: [aboveLeft]).isEmpty)
        let nearby = aboveLeft.offsetBy(dx: 3, dy: 0)
        let overlapping = [aboveLeft, aboveLeft.offsetBy(dx: 1, dy: 0)]
        precondition(DesktopWindow.visibleIndices(frames: overlapping, visible: [aboveLeft, nearby]).isEmpty)
        print("PASS: ambiguous Space geometry excluded, visible duplicates retained")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let screens = MacDesktop.screens()
        guard let primary = screens.first else {
            print("SKIP: No desktop available")
            return
        }
        precondition(primary.frame.origin == .zero)
        precondition(Set(screens.map(\.id)).count == screens.count)
        precondition(screens.allSatisfy { $0.frame.contains($0.visible) })
        let sample = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 320, height: 180),
                              styleMask: [.titled, .resizable, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        sample.title = "Jari test fixture"
        sample.orderBack(nil)
        defer { sample.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        let original = MacDesktop.topLeft(sample.frame, primaryHeight: primary.frame.height)
        try MacDesktop.requireUnchanged(screens, current: screens)
        do {
            try MacDesktop.requireUnchanged(screens, current: Array(screens.dropLast()))
            preconditionFailure("Display disconnection must abort restore")
        } catch {
            print("PASS: display disconnection rejected")
        }
        // Self AX dispatches directly into AppKit and must stay on the main thread.
        func samples() throws -> [DesktopWindow] {
            if MacDesktop.isTrusted {
                return try DesktopWindow.current([getpid(): "test.fixture"])
            }
            return try DesktopWindow.standard(pid: getpid(), bundle: "test.fixture")
        }
        let initial = try samples()
        precondition(initial.count == 1 && initial[0].matches(original))
        precondition(initial[0].info.titleKey.count == 64)
        let layout = try LayoutEngine.capture(name: "Fixture", screens: screens, windows: initial.map(\.info))
        for destination in screens {
            let target = CGRect(x: destination.visible.minX + 160, y: destination.visible.minY + 150,
                                width: 460, height: 320)
            initial[0].apply(target)
            try await Task.sleep(for: .milliseconds(200))
            precondition(MacDesktop.topLeft(sample.frame, primaryHeight: primary.frame.height) == target)
            let live = try samples()
            let moves = try LayoutEngine.moves(for: layout, screens: MacDesktop.screens(), windows: live.map(\.info))
            precondition(moves.count == 1 && live[0].matches(target))
            for move in moves { live[move.index].apply(move.frame) }
            try await Task.sleep(for: .milliseconds(200))
            precondition(live[0].matches(original))
            precondition(MacDesktop.topLeft(sample.frame, primaryHeight: primary.frame.height) == original)
            let kind = destination.builtIn ? "built-in" : "external"
            print("PASS: \(kind) display at \(destination.frame.origin)")
        }
        print("PASS: screen coordinates, title hashing and AX roundtrip on \(screens.count) screen(s)")
        print(MacDesktop.isTrusted ? "PASS: current desktop filtering" : "SKIP: current desktop filtering (untrusted)")
    }
}
