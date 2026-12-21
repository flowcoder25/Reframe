import Darwin
import Foundation
import CoreGraphics

@main
struct CoreChecks {
    static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    static func screen(_ id: String, _ x: CGFloat, _ y: CGFloat = 0, model: String = "Panel",
                       serial: String? = nil, scale: CGFloat = 1) -> Screen {
        Screen(id: id, name: model, builtIn: model == "Mac", model: model, serial: serial,
               frame: rect(x, y, 1000 * scale, 800 * scale + 40),
               visible: rect(x, y + 20, 1000 * scale, 800 * scale))
    }

    static func window(_ key: String, _ x: CGFloat, app: String = "editor") -> WindowInfo {
        WindowInfo(bundleID: app, titleKey: key, frame: rect(x, 100, 400, 400))
    }

    static func expectError<T>(_ expected: LayoutError, _ block: () throws -> T) throws {
        do {
            _ = try block()
            fatalError("Expected error: \(expected)")
        } catch let error as LayoutError {
            precondition(error == expected)
        }
    }

    static func main() throws {
        let mac = screen("mac", 0, model: "Mac")
        let left = screen("L", -1000)
        let right = screen("R", 1000)
        let screens = [mac, left, right]
        let windows = [window("a", -900), window("b", 1100), window("", 100, app: "notes")]
        let office = try LayoutEngine.capture(name: " Office ", screens: screens, windows: windows)
        precondition(office.name == "Office")
        precondition(office.windows.map(\.screenID) == ["L", "R", "mac"])
        let outside = try LayoutEngine.capture(name: "Offscreen", screens: screens,
                                               windows: [window("outside", 2200)])
        precondition(outside.windows.first?.screenID == "R")
        let live = [window("b", -900), window("new", 100), window("a", 100, app: "other")]
        let reversed = try LayoutEngine.moves(for: office, screens: [right, mac, left], windows: live)
        precondition(reversed == [Move(index: 1, frame: windows[0].frame),
                                  Move(index: 0, frame: windows[1].frame)])
        let partial = try LayoutEngine.moves(for: office, screens: screens, windows: [live[0]])
        precondition(partial == [Move(index: 0, frame: windows[1].frame)])
        let duplicated = try LayoutEngine.moves(for: office, screens: screens,
                                                windows: [window("", 1100), window("", -900)])
        precondition(duplicated.map(\.index) == [1, 0])
        for (savedKey, currentKey) in [("same", "same"), ("", ""), ("old", "new")] {
            let twins = try LayoutEngine.capture(name: "Twins", screens: screens,
                                                 windows: [window(savedKey, -900), window(savedKey, 1100)])
            for x: CGFloat in [1100, 1120] {
                let survivor = try LayoutEngine.moves(for: twins, screens: screens, windows: [window(currentKey, x)])
                precondition(survivor == [Move(index: 0, frame: windows[1].frame)])
            }
        }
        let reconnected = [screen("new-R", 3000), screen("new-L", 0, -80, scale: 2),
                           screen("mac", 2000, model: "Mac")]
        let scaled = try LayoutEngine.moves(for: office, screens: reconnected, windows: windows)
        precondition(scaled.map(\.frame) == [rect(200, 100, 800, 800), rect(3100, 100, 400, 400),
                                            rect(2100, 100, 400, 400)])
        let swapped = try LayoutEngine.moves(for: office, screens: [mac, screen("R", -1000), screen("L", 1000)],
                                             windows: windows)
        precondition(swapped[0].frame == windows[1].frame)
        let volatile = try LayoutEngine.capture(name: "Mirror IDs", screens: [
            screen("volatile:1", -1000), screen("volatile:2", 0)], windows: [windows[0]])
        let remapped = try LayoutEngine.moves(for: volatile, screens: [
            screen("volatile:2", -1000), screen("volatile:1", 0)], windows: windows)
        precondition(remapped[0].frame == windows[0].frame)
        precondition(!LayoutEngine.matches(office, screens: [mac, screen("1", 0), screen("2", 0)]))
        precondition(!LayoutEngine.matches(office, screens: [mac, left, left]))
        let serials = try LayoutEngine.capture(name: "Serial", screens: [
            screen("L", -1000, serial: "A"), screen("R", 1000, serial: "B")], windows: [windows[0]])
        let bySerial = try LayoutEngine.moves(for: serials, screens: [
            screen("1", -1000, serial: "B"), screen("2", 1000, serial: "A")], windows: windows)
        precondition(bySerial.first?.frame == windows[1].frame)
        precondition(!LayoutEngine.matches(serials, screens: [
            screen("L", -1000, serial: "C"), screen("R", 1000, serial: "B")]))
        let pad = screen("iPad", 1000, model: "Sidecar")
        let mobile = try LayoutEngine.capture(name: "Mobile", screens: [mac, pad], windows: [windows[1]])
        precondition(LayoutEngine.matches(mobile, screens: [mac, screen("next", 1000, model: "Sidecar")]))
        precondition(!LayoutEngine.matches(mobile, screens: [mac, right]))
        let oversized = WindowInfo(bundleID: "editor", titleKey: "", frame: rect(-300, -500, 1600, 1700))
        let solo = try LayoutEngine.capture(name: "Solo", screens: [mac], windows: [oversized])
        let clamped = try LayoutEngine.moves(for: solo, screens: [mac], windows: [oversized])
        precondition(clamped.first?.frame == mac.visible)
        try expectError(.mismatch) { try LayoutEngine.moves(for: office, screens: [mac], windows: windows) }
        try expectError(.missing) { try LayoutEngine.moves(for: office, screens: screens, windows: []) }
        try expectError(.empty) { try LayoutEngine.capture(name: "A", screens: [mac], windows: []) }
        try expectError(.invalid) { try LayoutEngine.capture(name: " ", screens: [mac], windows: windows) }
        let file = URL(fileURLWithPath: ".build/checks/\(UUID().uuidString)/layouts.json")
        let store = LayoutStore(url: file)
        let empty = try store.load()
        precondition(empty.isEmpty)
        try store.save([office, mobile, solo], replacing: empty)
        let loaded = try store.load()
        precondition(loaded == [office, mobile, solo])
        try expectError(.invalid) { try store.save([office, office], replacing: loaded) }
        let second = LayoutStore(url: file)
        let stale = try second.load()
        do {
            let fd = open(file.appendingPathExtension("lock").path, O_RDWR | O_EXLOCK | O_NONBLOCK)
            precondition(fd >= 0)
            defer { close(fd) }
            try expectError(.conflict) { try second.save([], replacing: stale) }
        }
        try store.save([mobile], replacing: loaded)
        try expectError(.conflict) { try second.save([office], replacing: stale) }
        let updated = try store.load()
        precondition(updated == [mobile])
        let malformed = Layout(id: UUID(), name: "Broken", date: Date(), screens: [mac], windows: office.windows)
        for bad in [Data("broken".utf8), try JSONEncoder().encode([malformed])] {
            try bad.write(to: file)
            try expectError(.read) { try store.load() }
            try expectError(.read) { try store.save([office], replacing: updated) }
            let original = try Data(contentsOf: file)
            precondition(original == bad)
        }
        print("Core checks passed")
    }
}
