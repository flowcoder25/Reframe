import SwiftUI

@MainActor
final class DisplaySettingsWindow: NSObject, NSWindowDelegate {
    static let shared = DisplaySettingsWindow()
    private var window: NSWindow?
    private var editor: DisplayEditor?

    func show() {
        if window == nil {
            let editor = DisplayEditor()
            let window = NSWindow(contentViewController: NSHostingController(rootView: DisplaySettings(editor: editor)))
            window.title = "디스플레이 설정"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
            self.editor = editor
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if editor?.deadline != nil { editor?.cancelPreview(); return false }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        editor?.cancelPreview()
        editor = nil
        window = nil
    }
}

@MainActor
final class DisplayEditor: ObservableObject {
    @Published var draft = DisplayPlan(panels: [])
    @Published var selected = 0
    @Published var reference = 0
    @Published var message = ""
    @Published var deadline: Date?
    @Published var name = ""
    @Published var presets: [String: DisplayPlan.Preset] = [:]
    private let trial: DisplayTrial
    private var baseline = DisplayPlan(panels: [])
    private static let key = "displayPresets.v1"
    private var canSave = true

    init(trial: DisplayTrial? = nil, loadPresets: Bool = true) {
        self.trial = trial ?? DisplayTrial()
        reload()
        if loadPresets, let data = UserDefaults.standard.data(forKey: Self.key) {
            do { presets = try JSONDecoder().decode([String: DisplayPlan.Preset].self, from: data) }
            catch { canSave = false; message = "저장된 화면 설정을 읽지 못했어요." }
        }
    }

    var changed: Bool { baseline.settings != draft.settings }
    var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var saveEnabled: Bool { canSave && draft.valid && !title.isEmpty && presets[title] == nil }

    func reload(_ feedback: String = "") {
        guard !trial.active else { return }
        do {
            let plan = try trial.read()
            guard plan.valid else { throw DisplayFailure.invalid }
            baseline = plan
            draft = plan
            select(0)
            message = feedback
        } catch {
            draft = DisplayPlan(panels: [])
            message = [feedback, error.localizedDescription].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    func checkForChanges() {
        guard deadline == nil, !trial.active else { return }
        if let current = try? trial.read(), current.sameHardware(as: baseline),
           current.settings == baseline.settings, !draft.panels.isEmpty { return }
        reload("화면 구성이 바뀌어 현재 설정을 다시 읽었어요.")
    }

    func select(_ index: Int) {
        guard draft.panels.indices.contains(index) else { return }
        selected = index
        reference = draft.panels.indices.first(where: { $0 != index }) ?? 0
    }

    func save() {
        guard saveEnabled else { return }
        do {
            var next = presets
            next[title] = draft.settings
            UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: Self.key)
            presets = next
            message = "‘\(title)’ 설정을 저장했어요."
            name = ""
        } catch { message = error.localizedDescription }
    }

    func load(_ title: String) {
        guard let settings = presets[title] else { return }
        do {
            draft = try baseline.loading(settings)
            message = "‘\(title)’ 미리보기"
        } catch { message = error.localizedDescription }
    }

    func preview() {
        guard deadline == nil else { return }
        message = ""
        do {
            try trial.preview(from: baseline, to: draft) { [weak self] error in
                self?.deadline = nil
                self?.reload(error?.localizedDescription ?? "시간이 지나 이전 설정으로 되돌렸어요.")
            }
            deadline = Date().addingTimeInterval(15)
        } catch {
            if trial.active { deadline = Date().addingTimeInterval(15) }
            report(error)
        }
    }

    private func report(_ error: Error) {
        if trial.active {
            message = "설정을 확인하지 못했어요. 시간이 지나면 복원을 다시 시도해요."
        } else {
            deadline = nil
            reload(error.localizedDescription)
        }
    }

    func cancelPreview() {
        // On quit the run loop may stop before the watchdog gets a chance to retry.
        for _ in 0..<2 where trial.active { finish(keep: false) }
    }

    func finish(keep: Bool) {
        guard deadline != nil else { return }
        do {
            try trial.finish(keep: keep)
            deadline = nil
            reload(keep ? "로그아웃할 때까지 이 설정을 유지해요." : "이전 설정으로 되돌렸어요.")
        } catch { report(error) }
    }
}
