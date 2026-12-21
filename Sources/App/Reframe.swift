import SwiftUI

@MainActor
final class Desk: ObservableObject {
    @Published var screens: [Screen] = []
    @Published var trusted = false
    @Published var layouts: [Layout] = []
    @Published var confirmation: DeskView.Change? {
        didSet {
            // Give the alert's save or delete action priority over queued work.
            if confirmation == nil && waitingForIdle { scheduleRestore() }
        }
    }
    @Published var name = ""
    @Published var readError: String?
    @Published var feedback = ""
    @Published var busy = false
    @Published var tileKeys = Set<TileAction>()
    private let tiling = Tiling()
    weak var tilePanel: NSPopover?
    var previousApp: NSRunningApplication?

    private var tileApp: NSRunningApplication? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = front.processIdentifier == getpid() ? (tilePanel?.isShown == true ? previousApp : nil) : front
        guard let app, app.processIdentifier != getpid(), app.activationPolicy == .regular,
              !app.isHidden, !app.isTerminated else { return nil }
        return app
    }

    func tile(_ action: TileAction) {
        guard !busy, confirmation == nil else { NSSound.beep(); return }
        trusted = readTrust()
        guard trusted else {
            feedback = "시스템 설정에서 Reframe Preview의 창 제어 권한을 허용해 주세요."
            NSSound.beep()
            return
        }
        guard let app = tileApp, let bundle = app.bundleIdentifier else {
            feedback = TileError.noWindow.localizedDescription
            NSSound.beep()
            return
        }
        let pid = app.processIdentifier
        let displays = readScreens()
        busy = true
        feedback = "창을 배치하고 있어요…"
        Task {
            defer { finishOperation() }
            do {
                try await tiling.perform(action, pid: pid, bundle: bundle, screens: displays) { [weak self] in
                    self?.tileApp == app && !app.isTerminated
                }
                feedback = action.shortcut.title + " 적용"
            } catch {
                feedback = error.localizedDescription
                NSSound.beep()
            }
        }
    }

    private let store: LayoutStore
    private let readScreens: @MainActor () -> [Screen]
    private let readTrust: @MainActor () -> Bool
    private let apply: @MainActor (Layout) async throws -> RestoreResult
    private let delay: Duration
    private struct DisplayIdentity: Hashable {
        let id: String
        let model: String
        let serial: String?
        let fallbackName: String?
        let builtIn: Bool

        init(_ screen: Screen) {
            id = screen.id
            model = screen.model
            serial = screen.serial
            fallbackName = id.hasPrefix("volatile:") && serial == nil ? screen.name : nil
            builtIn = screen.builtIn
        }
    }

    private var hasBaseline = false
    private var debounce: Task<Void, Never>?
    private var waitingForIdle = false

    init(store: LayoutStore = LayoutStore(),
         screens: @escaping @MainActor () -> [Screen] = { MacDesktop.screens() },
         trusted: @escaping @MainActor () -> Bool = { MacDesktop.isTrusted },
         restore: @escaping @MainActor (Layout) async throws -> RestoreResult = { try await MacDesktop.restore($0) },
         delay: Duration = .seconds(2)) {
        self.store = store
        self.readScreens = screens
        self.readTrust = trusted
        self.apply = restore
        self.delay = delay
    }

    var automaticLayout: Layout? {
        layouts.first { LayoutEngine.matches($0, screens: screens) }
    }

    var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canCapture: Bool { trusted && !busy && readError == nil && !screens.isEmpty }

    var suggestion: String {
        if screens.contains(where: { $0.name.localizedCaseInsensitiveContains("iPad") }) {
            return "강의 · iPad"
        }
        if screens.count == 1 && screens[0].builtIn { return "맥북 단독" }
        if screens.filter({ !$0.builtIn }).count >= 2 { return "사무실" }
        return "화면 \(screens.count)대"
    }

    func refresh() {
        refresh(screenNotification: false)
    }

    func screenParametersChanged() {
        refresh(screenNotification: true)
    }

    private func refresh(screenNotification: Bool) {
        trusted = readTrust()
        let next = readScreens()
        let changed = Set(screens.map(DisplayIdentity.init)) != Set(next.map(DisplayIdentity.init))
        let pending = debounce != nil || waitingForIdle
        // Geometry updates can extend a pending transition but never start one.
        if hasBaseline && (changed || (pending && (screenNotification || next != screens))) {
            scheduleRestore()
        }
        hasBaseline = true
        if next != screens {
            let autoName = changed || name == suggestion || trimmed.isEmpty
            screens = next
            if autoName { name = suggestion }
            feedback = ""
        }
        guard !busy else { return }
        do {
            layouts = try store.load()
            readError = nil
        } catch {
            layouts = []
            readError = error.localizedDescription
        }
    }

    private func cancelPendingRestore() {
        debounce?.cancel()
        debounce = nil
        waitingForIdle = false
    }

    private func scheduleRestore() {
        cancelPendingRestore()
        debounce = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.debounce = nil
            self.restoreWhenIdle()
        }
    }

    private func restoreWhenIdle() {
        waitingForIdle = true
        guard !busy, confirmation == nil else { return }
        refresh()
        // A new screen snapshot during refresh starts another settling interval.
        guard debounce == nil else { return }
        waitingForIdle = false
        guard canCapture, let layout = automaticLayout else { return }
        startRestore(layout, automatic: true)
    }

    private func finishOperation() {
        busy = false
        if waitingForIdle { restoreWhenIdle() }
    }

    private func persist(_ updated: [Layout]) throws {
        guard readError == nil else { throw LayoutError.read }
        do {
            try store.save(updated, replacing: layouts)
            layouts = updated
        } catch {
            let failure = error
            do { layouts = try store.load() }
            catch {
                layouts = []
                readError = error.localizedDescription
            }
            throw failure
        }
    }

    func prefer(_ layout: Layout) {
        guard !busy, layouts.contains(layout), LayoutEngine.matches(layout, screens: screens) else { return }
        do {
            try persist([layout] + layouts.filter { $0.id != layout.id })
            feedback = "이 화면 구성에서는 ‘\(layout.name)’ 배치를 자동으로 적용해요."
        } catch { feedback = error.localizedDescription }
    }

    func remove(_ layout: Layout) {
        guard !busy, layouts.contains(layout) else { return }
        do {
            try persist(layouts.filter { $0.id != layout.id })
            feedback = "‘\(layout.name)’ 배치를 삭제했어요."
        } catch { feedback = error.localizedDescription }
    }

    func capture(_ title: String, replacing old: Layout?) {
        guard canCapture, old == layouts.first(where: { $0.name == title }) else { return }
        cancelPendingRestore()
        busy = true
        feedback = "창 위치를 확인하고 있어요…"
        Task {
            defer { finishOperation() }
            do {
                let saved = try await MacDesktop.capture(name: title)
                try persist([saved] + layouts.filter { $0.id != old?.id })
                name = title
                feedback = "‘\(title)’에 창 \(saved.windows.count)개를 저장했어요."
            } catch { feedback = error.localizedDescription }
        }
    }

    func restore(_ layout: Layout) {
        guard canCapture else { return }
        cancelPendingRestore()
        startRestore(layout, automatic: false)
    }

    private func startRestore(_ layout: Layout, automatic: Bool) {
        busy = true
        let prefix = automatic ? "‘\(layout.name)’ 자동 적용 · " : ""
        feedback = automatic ? "‘\(layout.name)’ 배치를 자동으로 적용하고 있어요…" : "‘\(layout.name)’ 배치를 복원하고 있어요…"
        Task {
            defer { finishOperation() }
            do {
                let result = try await apply(layout)
                var lines = ["창 \(result.moved)개 복원"]
                if result.missing > 0 { lines.append("\(result.missing)개 찾지 못함") }
                if result.failed > 0 { lines.append("\(result.failed)개 이동 실패") }
                feedback = prefix + lines.joined(separator: " · ")
            } catch { feedback = prefix + error.localizedDescription }
        }
    }
}

@MainActor
func setupPanel(_ panel: NSPopover, desk: Desk) {
    guard panel.contentViewController == nil else { return }
    let root = DeskView(desk: desk)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak panel] size in
            if panel?.contentSize != size { panel?.contentSize = size }
        }
    let host = NSHostingController(rootView: root)
    host.sizingOptions = [.preferredContentSize]
    panel.contentViewController = host
    panel.contentSize = host.view.fittingSize
}

#if !UI_CHECK
@main
@MainActor
final class Reframe: NSObject, NSApplicationDelegate {
    private let desk = Desk()
    private let tileKeys = TileKeys()
    private let panel = NSPopover()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var initialPresentationPending = true

    static func main() {
        if CommandLine.arguments.count == 2, let command = LoginCommand(rawValue: CommandLine.arguments[1]) {
            exit(command.run())
        }
        let app = NSApplication.shared
        let delegate = Reframe()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
        let icon = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            for box in [CGRect(x: 1.5, y: 6.5, width: 13, height: 9),
                        CGRect(x: 7.5, y: 2.5, width: 11, height: 7.5)] {
                let path = NSBezierPath(roundedRect: box, xRadius: 1.4, yRadius: 1.4)
                path.lineWidth = 1.5
                box.insetBy(dx: -1, dy: -1).fill(using: .clear)
                path.stroke()
            }
            return true
        }
        icon.isTemplate = true
        status.button?.image = icon
        status.button?.setAccessibilityLabel("Reframe Preview")
        status.button?.toolTip = "Reframe Preview"
        status.button?.target = self
        status.button?.action = #selector(toggle)
        panel.behavior = .transient
        desk.refresh()
        desk.tilePanel = panel
        rememberFrontApp()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(rememberFrontApp(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        tileKeys.start(desk)
        guard !atLogin else { return }
        // Let Launch Services finish activation and AppKit place the status item.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.initialPresentationPending, !self.panel.isShown else { return }
            self.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) { desk.refresh() }
    func applicationDidChangeScreenParameters(_ notification: Notification) { desk.screenParametersChanged() }

    func applicationWillTerminate(_ notification: Notification) {
        tileKeys.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func rememberFrontApp(_ notification: Notification? = nil) {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() {
            desk.previousApp = app
        }
    }

    @objc private func toggle() {
        if panel.isShown { panel.performClose(nil) } else { show() }
    }

    private func show() {
        guard let button = status.button else { return }
        initialPresentationPending = false
        desk.refresh()
        // Background login needs the desk and hotkeys, but no SwiftUI view tree.
        setupPanel(panel, desk: desk)
        rememberFrontApp()
        NSApp.activate()
        if !panel.isShown {
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        panel.contentViewController?.view.window?.makeKey()
    }
}
#endif
