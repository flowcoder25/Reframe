#if UI_CHECK
import SwiftUI

// Build the same offscreen popover in both versions without registering hotkeys,
// reading saved layouts, prompting for access, or moving any windows.
@main
@MainActor
enum Panel {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let desk = Desk()
        desk.trusted = true
        for (id, x, width, height) in [("Left", -2560, 2560, 1440), ("Main", 0, 2560, 1440), ("Mac", 2560, 1512, 982)] {
            let frame = CGRect(x: x, y: 0, width: width, height: height)
            desk.screens.append(Screen(id: id, name: id, builtIn: id == "Mac", model: id,
                                       serial: id, frame: frame, visible: frame))
        }
        desk.name = desk.suggestion
        let windows = (0..<11).map { index in
            Placement(bundleID: "sample", titleKey: "", screenID: desk.screens[index % 3].id,
                      relative: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        }
        desk.layouts = [Layout(id: UUID(), name: desk.name, date: Date(), screens: desk.screens, windows: windows)]
        let panel = NSPopover()
        if !CommandLine.arguments.contains("--deferred") {
            setupPanel(panel, desk: desk)
            panel.contentViewController?.view.layoutSubtreeIfNeeded()
        }
        FileHandle.standardOutput.write(Data("ready\n".utf8))
        withExtendedLifetime((panel, desk)) {
            RunLoop.main.run(until: Date().addingTimeInterval(Double(CommandLine.arguments[1])!))
        }
    }
}
#endif
