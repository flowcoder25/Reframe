import AppKit

enum TileAction: UInt32, CaseIterable, Sendable {
    // Values 1...15 are part of the reframe-core ABI.
    case left = 1, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds, maximize, center
    case nextScreen, undo
}

private extension ReframeRect {
    init?(_ r: CGRect) {
        guard let x = Int32(exactly: r.origin.x.rounded()), let y = Int32(exactly: r.origin.y.rounded()),
              let w = Int32(exactly: r.size.width.rounded()), let h = Int32(exactly: r.size.height.rounded()),
              w > 0, h > 0 else { return nil }
        self.init(x: x, y: y, width: w, height: h)
    }
}

enum TileError: LocalizedError {
    case noWindow, noTarget, noUndo, failed

    var errorDescription: String? {
        switch self {
        case .noWindow: return "앞에 있는 앱에서 이동할 수 있는 창을 찾지 못했어요."
        case .noTarget: return "창을 배치할 화면을 찾지 못했어요."
        case .noUndo: return "이 창에서 되돌릴 배치가 없어요."
        case .failed: return "앱이 요청한 창 크기나 위치를 적용하지 못했어요."
        }
    }
}

struct TileUndo {
    let window: DesktopWindow
    let screens: [Screen]
    let actual: CGRect

    func target(for current: DesktopWindow, on displays: [Screen]) -> CGRect? {
        guard screens == displays, current.sameWindow(as: window), current.matches(actual) else { return nil }
        return window.info.frame
    }
}

actor Tiling {
    private var last: TileUndo?

    static func target(_ action: TileAction, window: CGRect, screens: [Screen]) -> CGRect? {
        guard let input = ReframeRect(window) else { return nil }
        func area(_ index: Int) -> CGFloat {
            let overlap = window.intersection(screens[index].frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let index = screens.indices.max(by: { area($0) < area($1) }), area(index) > 0 else { return nil }
        let next = action == .nextScreen
        guard !next || screens.count > 1,
              let work = ReframeRect(screens[next ? (index + 1) % screens.count : index].visible)
        else { return nil }
        let result = reframe_snap(work, input, (next ? TileAction.center : action).rawValue)
        guard result.width > 0 && result.height > 0 else { return nil }
        return CGRect(x: Int(result.x), y: Int(result.y), width: Int(result.width), height: Int(result.height))
    }

    func perform(_ action: TileAction, pid: pid_t, bundle: String, screens: [Screen],
                 stillActive: @MainActor @Sendable () -> Bool) async throws {
        guard let current = try DesktopWindow.focused(pid: pid, bundle: bundle) else {
            throw TileError.noWindow
        }
        let target: CGRect
        if action == .undo {
            guard let frame = last?.target(for: current, on: screens) else { throw TileError.noUndo }
            target = frame
        } else {
            guard let frame = Self.target(action, window: current.info.frame, screens: screens)
            else { throw TileError.noTarget }
            target = frame
        }
        guard !current.matches(target) else { return }
        guard try current.isFocused(in: pid), current.matches(current.info.frame),
              await stillActive() else { throw TileError.noWindow }
        try MacDesktop.requireUnchanged(screens, current: await MacDesktop.screens())
        current.apply(target, tiling: true)
        try await Task.sleep(for: .milliseconds(150))
        try MacDesktop.requireUnchanged(screens, current: await MacDesktop.screens())
        guard let actual = current.observedFrame, ReframeRect(actual) != nil else { throw TileError.failed }
        let succeeded = DesktopWindow.closeEnough(actual, target)
        // Keep the original frame even when an app clamps the requested size.
        // A partial undo can be retried against the newly observed frame.
        if action == .undo && succeeded {
            last = nil
        } else if !DesktopWindow.closeEnough(actual, current.info.frame) {
            let original = action == .undo ? last?.window ?? current : current
            last = TileUndo(window: original, screens: screens, actual: actual)
        }
        guard succeeded else { throw TileError.failed }
    }
}
