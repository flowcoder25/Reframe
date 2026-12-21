#if UI_CHECK
import Foundation

@main
@MainActor
enum AutoChecks {
    @MainActor
    private final class Desktop {
        var screens: [Screen] = []
        var trusted = true
        var calls: [String] = []
        var hold = false
        var fail = false
        private var restoring = false

        func makeDesk(_ store: LayoutStore) -> Desk {
            Desk(store: store, screens: { self.screens }, trusted: { self.trusted },
                 restore: { try await self.restore($0) }, delay: .milliseconds(30))
        }

        private func restore(_ layout: Layout) async throws -> RestoreResult {
            precondition(!restoring, "Concurrent restores")
            restoring = true
            defer { restoring = false }
            calls.append(layout.name)
            while hold { try await Task.sleep(for: .milliseconds(5)) }
            if fail { throw LayoutError.missing }
            return RestoreResult(moved: 1, missing: 0, failed: 0)
        }

        func expect(_ expected: [String], line: UInt = #line) async throws {
            // A new snapshot during refresh starts another debounce. Allow for
            // scheduler delays, but never accept a different order or extra call.
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while calls.count < expected.count && expected.starts(with: calls) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(calls == expected, "Line \(line): expected \(expected), got \(calls)")
            // Keep the entire observation window for duplicates and no-call cases.
            try await Task.sleep(for: .milliseconds(140))
            precondition(calls == expected, "Line \(line): expected \(expected), got \(calls)")
            calls = []
        }
    }

    static func main() async throws {
        func screen(_ id: String, _ model: String, _ x: CGFloat, serial: String? = nil) -> Screen {
            let frame = CGRect(x: x, y: 0, width: 1500, height: 900)
            return Screen(id: id, name: model, builtIn: model == "Mac", model: model,
                          serial: serial, frame: frame, visible: frame)
        }
        let mac = screen("internal", "Mac", 0)
        let left = screen("left", "LCD", -1500)
        let right = screen("right", "LCD", 1500)
        let tablet = screen("tablet", "iPad", 1500)
        func sample(_ name: String, _ screens: [Screen]) throws -> Layout {
            try LayoutEngine.capture(name: name, screens: screens, windows: [
                WindowInfo(bundleID: "sample", titleKey: "", frame: mac.frame)
            ])
        }
        let solo = try sample("Solo", [mac])
        let single = try sample("Single", [mac, left])
        let dual = try sample("Dual", [mac, left, right])
        let ipad = try sample("Tablet", [mac, tablet])
        let other = try sample("Alternate", dual.screens)
        let store = LayoutStore(url: URL(fileURLWithPath: ".build/auto-\(UUID())/layouts.json"))
        try store.save([solo, single, dual, ipad, other], replacing: [])

        let desktop = Desktop()
        desktop.screens = solo.screens
        var desk = desktop.makeDesk(store)
        func change(_ screens: [Screen]) {
            desktop.screens = screens
            desk.screenParametersChanged()
        }

        desk.refresh()
        precondition(desk.automaticLayout?.id == solo.id)
        try await desktop.expect([])
        change(single.screens)
        try await Task.sleep(for: .milliseconds(5))
        change(dual.screens)
        change(dual.screens)
        precondition(desktop.calls.isEmpty && !desk.busy)
        try await desktop.expect(["Dual"])
        change([screen("right", "LCD", 1800), left, mac])
        desk.refresh()
        try await desktop.expect([])

        desk.prefer(other)
        precondition(desk.automaticLayout?.id == other.id)
        let saved = try store.load()
        precondition(saved.first?.id == other.id && saved.count == 5)
        desk = desktop.makeDesk(store)
        desk.refresh()
        precondition(desk.automaticLayout?.id == other.id)
        try await desktop.expect([])

        change(single.screens)
        change(solo.screens)
        try await desktop.expect(["Solo"])
        change(ipad.screens)
        try await desktop.expect(["Tablet"])
        change(solo.screens)
        try await desktop.expect(["Solo"])

        change(dual.screens)
        change([mac, screen("unknown", "Projector", 1500)])
        precondition(desk.automaticLayout == nil)
        try await desktop.expect([])
        change(single.screens)
        try await desktop.expect(["Single"])
        change([mac, screen("left", "Projector", 1500)])
        precondition(desk.automaticLayout == nil)
        try await desktop.expect([])
        change(solo.screens)
        desktop.trusted = false
        try await desktop.expect([])
        desktop.trusted = true
        desk.refresh()
        try await desktop.expect([])

        // The live snapshot may change before the next notification arrives.
        change(single.screens)
        desktop.screens = ipad.screens
        try await desktop.expect(["Tablet"])

        // A temporary display ID may be reused by a different device.
        change([mac, screen("volatile:2", "LCD", 1500, serial: "A")])
        try await desktop.expect(["Single"])
        change([mac, screen("volatile:2", "iPad", 1500, serial: "A")])
        try await desktop.expect(["Tablet"])
        change([mac, screen("volatile:2", "iPad", 1500, serial: "B")])
        try await desktop.expect(["Tablet"])

        desk.confirmation = DeskView.Change(layout: ipad, delete: true)
        change(solo.screens)
        try await desktop.expect([])
        desk.confirmation = nil
        try await desktop.expect(["Solo"])

        change(dual.screens)
        desk.restore(dual)
        try await desktop.expect(["Dual"])

        desktop.hold = true
        change(single.screens)
        try await desktop.expect(["Single"])
        precondition(desk.busy)
        change(solo.screens)
        change(ipad.screens)
        try await desktop.expect([])
        desktop.hold = false
        try await desktop.expect(["Tablet"])
        precondition(!desk.busy)

        desktop.fail = true
        change(solo.screens)
        try await desktop.expect(["Solo"])
        precondition(!desk.busy && !desk.feedback.isEmpty)
        desktop.fail = false
        change(dual.screens)
        try await desktop.expect(["Alternate"])

        // Anonymous wireless displays can differ only by name.
        func wireless(_ name: String) -> Screen {
            Screen(id: "volatile:2", name: name, builtIn: false, model: "0-0",
                   serial: nil, frame: right.frame, visible: right.visible)
        }
        let office = try sample("Office", [mac, wireless("Office TV")])
        let home = try sample("Home", [mac, wireless("Home TV")])
        try store.save(saved + [office, home], replacing: saved)
        change(office.screens)
        try await desktop.expect(["Office"])
        change(home.screens)
        try await desktop.expect(["Home"])
        print("Automatic layout checks passed")
    }
}
#endif
