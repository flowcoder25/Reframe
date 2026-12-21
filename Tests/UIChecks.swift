#if UI_CHECK
import SwiftUI

@main
@MainActor
enum UIChecks {
    static func main() throws {
        _ = NSApplication.shared
        let panel = NSPopover()
        let desk = Desk()
        desk.tilePanel = panel
        func screen(_ id: String, _ x: CGFloat, _ builtin: Bool = false) -> Screen {
            let frame = CGRect(x: x, y: builtin && x > 0 ? 458 : 0,
                               width: builtin ? 1512 : 2560, height: builtin ? 982 : 1440)
            return Screen(id: id, name: id, builtIn: builtin, model: builtin ? "Mac" : "Display",
                          serial: id, frame: frame, visible: frame)
        }
        desk.screens = [screen("Main", 0), screen("Left", -2560), screen("Mac", 2560, true)]
        desk.name = desk.suggestion
        func render(_ name: String, dark: Bool = false) throws {
            let root = DeskView(desk: desk).background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: root)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: ".build/\(name).png"))
        }
        precondition(panel.contentViewController == nil)
        setupPanel(panel, desk: desk)
        guard let firstHost = panel.contentViewController else { preconditionFailure("Missing panel host") }
        func checkSize() -> CGFloat {
            let view = panel.contentViewController!.view
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            print("Panel:", panel.contentSize)
            return panel.contentSize.height
        }
        let denied = checkSize()
        try render("denied")
        desk.trusted = true
        let authorized = checkSize()
        func sample(_ name: String, _ screens: [Screen]) -> Layout {
            let windows = screens.flatMap { screen in
                [0.0, 0.5].map { x in
                    Placement(bundleID: "sample", titleKey: "", screenID: screen.id,
                              relative: CGRect(x: x, y: 0, width: 0.5, height: 1))
                }
            }
            return Layout(id: UUID(), name: name, date: Date(), screens: screens, windows: windows)
        }
        desk.layouts = [sample("사무실", desk.screens), sample("맥북 단독", [screen("Mac", 0, true)]),
                        sample("강의 · iPad", [screen("Mac", 0, true), screen("iPad", 1512)])]
        setupPanel(panel, desk: desk)
        precondition(panel.contentViewController === firstHost, "Reopening must reuse the original SwiftUI host")
        let populated = checkSize()
        precondition(denied > authorized && populated > authorized)
        try render("saved")
        try render("dark", dark: true)
    }
}
#endif
