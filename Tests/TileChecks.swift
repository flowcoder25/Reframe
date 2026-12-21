import AppKit

@main
struct TileChecks {
    @MainActor static func main() async throws {
        func screen(_ id: String, _ x: CGFloat) -> Screen {
            let frame = CGRect(x: x, y: -500, width: 1001, height: 901)
            return Screen(id: id, name: id, builtIn: false, model: "", serial: nil, frame: frame,
                          visible: frame.insetBy(dx: 10, dy: 20))
        }
        let a = screen("a", -1001)
        let b = screen("b", 0)
        let screens = [a, b]
        let window = CGRect(x: -300, y: 0, width: 400, height: 300)
        func target(_ action: TileAction) -> CGRect? {
            Tiling.target(action, window: window, screens: screens)
        }
        precondition(target(.left) == CGRect(x: -991, y: -480, width: 490, height: 861))
        precondition(target(.bottomRight) == CGRect(x: -501, y: -50, width: 491, height: 431))
        precondition(target(.nextScreen) == CGRect(x: 300, y: -200, width: 400, height: 300))
        precondition(target(.maximize) == a.visible)
        precondition(target(.undo) == nil)
        precondition(Tiling.target(.nextScreen, window: b.frame, screens: screens) == a.visible)
        precondition(Tiling.target(.nextScreen, window: window, screens: [a]) == nil)
        precondition(Tiling.target(.left, window: .null, screens: screens) == nil)
        precondition(Tiling.target(.center, window: .infinite, screens: screens) == nil)
        precondition(Tiling.target(.right, window: window, screens: []) == nil)
        precondition(Set(TileAction.allCases.map { $0.shortcut.key }).count == 17)
        for action in TileAction.allCases where action.rawValue <= 15 {
            guard let result = target(action), a.visible.contains(result) else { preconditionFailure() }
        }
        precondition(!DesktopWindow.canTile(from: window, to: a.visible, resizable: false))
        precondition(DesktopWindow.canTile(from: window, to: target(.center)!, resizable: false))
        precondition(DesktopWindow.canTile(from: window, to: a.visible, resizable: true))
        print("PASS: Swift/Rust geometry, screen choice, fixed-size rules and unique key codes")
        guard ProcessInfo.processInfo.environment["REFRAME_HEADLESS"] != "1" else { return }
        try await checkUndo()
    }

    @MainActor private static func checkUndo() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let displays = MacDesktop.screens()
        guard let primary = displays.first else {
            print("SKIP: AX undo fixture requires a desktop")
            return
        }
        func fixture(_ x: CGFloat, resizable: Bool) -> NSWindow {
            var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
            if resizable { style.insert(.resizable) }
            let window = NSWindow(contentRect: CGRect(x: x, y: 100, width: 320, height: 180),
                                  styleMask: style, backing: .buffered, defer: false)
            window.orderBack(nil)
            return window
        }
        let fixed = fixture(100, resizable: false)
        let sample = fixture(460, resizable: true)
        defer { fixed.orderOut(nil); sample.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(150))
        func frame(_ window: NSWindow) -> CGRect {
            MacDesktop.topLeft(window.frame, primaryHeight: primary.frame.height)
        }
        let windows = try DesktopWindow.standard(pid: getpid(), bundle: "test.fixture")
        guard let first = windows.first(where: { $0.matches(frame(fixed)) }),
              let second = windows.first(where: { $0.matches(frame(sample)) }) else {
            preconditionFailure("Both AX fixtures must be visible")
        }
        first.apply(primary.visible, tiling: true)
        precondition(first.matches(first.info.frame), "A failed resize must not reposition a fixed-size window")
        // Emulate a size clamp and use the actual resulting frame to gate undo.
        sample.setFrameOrigin(CGPoint(x: 240, y: 150))
        let actual = frame(sample)
        let undo = TileUndo(window: second, screens: displays, actual: actual)
        precondition(undo.target(for: second, on: displays) == second.info.frame)
        precondition(undo.target(for: second, on: []) == nil)
        fixed.setFrameOrigin(sample.frame.origin)
        precondition(undo.target(for: first, on: displays) == nil)
        sample.setFrameOrigin(CGPoint(x: 230, y: 140))
        precondition(undo.target(for: second, on: displays) == nil)
        print("PASS: fixed-size AX window unchanged and undo gated by identity, actual frame and displays")
    }
}
