import AppKit
import ApplicationServices
import CryptoKit

struct RestoreResult: Sendable {
    let moved: Int
    let missing: Int
    let failed: Int
}

private enum DesktopError: LocalizedError {
    case permission, unavailable, changed, incomplete

    var errorDescription: String? {
        switch self {
        case .incomplete: return "일부 앱의 창 정보를 읽지 못해 작업을 중단했어요. 잠시 후 다시 시도해 주세요."
        case .permission: return "시스템 설정에서 Reframe Preview의 창 제어 권한을 허용해 주세요."
        case .unavailable: return "현재 데스크탑의 창 목록을 읽을 수 없어요."
        case .changed: return "디스플레이 구성이 바뀌었어요. 다시 시도해 주세요."
        }
    }
}

private func digest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}

enum MacDesktop {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    @MainActor static func requestAccess() {
        // kAXTrustedCheckOptionPrompt is imported as mutable global state.
        let options = ["AXTrustedCheckOptionPrompt": true]
        if !AXIsProcessTrustedWithOptions(options as CFDictionary),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func topLeft(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    @MainActor static func screens() -> [Screen] {
        let displays = NSScreen.screens
        guard let height = displays.first?.frame.height else { return [] }
        let identified = displays.compactMap { screen -> (NSScreen, CGDirectDisplayID, String)? in
            guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return nil }
            let display = number.uint32Value
            let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue()
            return (screen, display, uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "")
        }
        let counts = Dictionary(grouping: identified, by: { $0.2 }).mapValues(\.count)
        return identified.map { screen, display, key in
            let id = key.isEmpty || counts[key] != 1 ? "volatile:\(display)" : key
            let model = "\(CGDisplayVendorNumber(display))-\(CGDisplayModelNumber(display))"
            let serial = CGDisplaySerialNumber(display)
            return Screen(id: id, name: screen.localizedName, builtIn: CGDisplayIsBuiltin(display) != 0,
                          model: model, serial: serial == 0 ? nil : digest("\(model)-\(serial)"),
                          frame: topLeft(screen.frame, primaryHeight: height),
                          visible: topLeft(screen.visibleFrame, primaryHeight: height))
        }
    }

    @MainActor private static func applications() throws -> [pid_t: String] {
        guard isTrusted else { throw DesktopError.permission }
        var apps: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && !app.isHidden && !app.isTerminated && app.processIdentifier != getpid() {
            apps[app.processIdentifier] = app.bundleIdentifier
        }
        return apps
    }

    @MainActor static func capture(name: String) async throws -> Layout {
        let displays = screens()
        let apps = try applications()
        let layout = try await Task.detached(priority: .userInitiated) {
            let windows = try DesktopWindow.current(apps).map(\.info)
            return try LayoutEngine.capture(name: name, screens: displays, windows: windows)
        }.value
        try requireUnchanged(displays, current: screens())
        return layout
    }

    static func requireUnchanged(_ expected: [Screen], current: [Screen]) throws {
        guard expected == current else { throw DesktopError.changed }
    }

    @MainActor static func restore(_ layout: Layout) async throws -> RestoreResult {
        let displays = screens()
        let bundles = Set(layout.windows.map(\.bundleID))
        let apps = try applications().filter { bundles.contains($0.value) }
        return try await Task.detached(priority: .userInitiated) {
            let windows = try DesktopWindow.current(apps)
            let moves = try LayoutEngine.moves(for: layout, screens: displays, windows: windows.map(\.info))
            for move in moves {
                try requireUnchanged(displays, current: await screens())
                windows[move.index].apply(move.frame)
            }
            try await Task.sleep(for: .milliseconds(150))
            try requireUnchanged(displays, current: await screens())
            let moved = moves.filter { windows[$0.index].matches($0.frame) }.count
            return RestoreResult(moved: moved, missing: layout.windows.count - moves.count,
                                 failed: moves.count - moved)
        }.value
    }
}

struct DesktopWindow {
    let info: WindowInfo
    private let element: AXUIElement

    // Public AX has no Space identifier. Intersect with on-screen WindowServer
    // geometry per process, without reading any WindowServer titles or pixels.
    static func current(_ apps: [pid_t: String]) throws -> [DesktopWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else {
            throw DesktopError.unavailable
        }
        var bounds: [pid_t: [CGRect]] = [:]
        for row in list {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, apps[pid] != nil,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let data = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: data) else { continue }
            bounds[pid, default: []].append(frame)
        }
        var result: [DesktopWindow] = []
        for pid in bounds.keys.sorted() {
            guard let bundle = apps[pid], let visible = bounds[pid] else { continue }
            let candidates = try standard(pid: pid, bundle: bundle)
            let indices = visibleIndices(frames: candidates.map { $0.info.frame }, visible: visible)
            result.append(contentsOf: indices.map { candidates[$0] })
        }
        guard MacDesktop.isTrusted else { throw DesktopError.permission }
        return result
    }

    // Each group shares the same possible WindowServer rows. Require enough
    // rows for every AX window and reject overlapping groups instead of guessing.
    static func visibleIndices(frames: [CGRect], visible: [CGRect]) -> [Int] {
        let rows = frames.map { frame in visible.indices.filter { closeEnough(frame, visible[$0]) } }
        let groups = Dictionary(grouping: frames.indices, by: { rows[$0] })
        var used = Set<Int>()
        var shared = Set<Int>()
        for group in groups.keys {
            shared.formUnion(used.intersection(group))
            used.formUnion(group)
        }
        return groups.flatMap { group, indices -> [Int] in
            guard indices.count <= group.count, shared.isDisjoint(with: group) else { return [] }
            return indices
        }.sorted()
    }

    static func standard(pid: pid_t, bundle: String) throws -> [DesktopWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let elements = try attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return try elements.compactMap { element in
            AXUIElementSetMessagingTimeout(element, 0.3)
            guard try attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  try attribute(element, kAXMinimizedAttribute) as? Bool == false,
                  try attribute(element, "AXFullScreen") as? Bool != true,
                  let frame = try frame(of: element), !frame.isEmpty,
                  try settable(element, kAXPositionAttribute) else { return nil }
            let title = try attribute(element, kAXTitleAttribute) as? String ?? ""
            let info = WindowInfo(bundleID: bundle, titleKey: title.isEmpty ? "" : digest(title), frame: frame)
            return DesktopWindow(info: info, element: element)
        }
    }

    // An unsupported attribute is normal. Never match or save a partial
    // collection after a communication error. Retry reads only, never writes.
    static func read(_ operation: () -> AXError) throws -> Bool {
        var status = operation()
        if status == .cannotComplete || status == .failure { status = operation() }
        switch status {
        case .success: return true
        case .apiDisabled: throw DesktopError.permission
        case .cannotComplete, .failure, .invalidUIElement: throw DesktopError.incomplete
        default: return false
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) throws -> CFTypeRef? {
        var result: CFTypeRef?
        let found = try read { AXUIElementCopyAttributeValue(element, name as CFString, &result) }
        return found ? result : nil
    }

    private static func settable(_ element: AXUIElement, _ name: String) throws -> Bool {
        var flag = DarwinBoolean(false)
        let found = try read { AXUIElementIsAttributeSettable(element, name as CFString, &flag) }
        return found && flag.boolValue
    }

    private static func frame(of element: AXUIElement) throws -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = try attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let dimensions = try attribute(element, kAXSizeAttribute), CFGetTypeID(dimensions) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func closeEnough(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 2 && abs(lhs.minY - rhs.minY) <= 2 &&
        abs(lhs.width - rhs.width) <= 2 && abs(lhs.height - rhs.height) <= 2
    }

    func sameWindow(as other: DesktopWindow) -> Bool {
        CFEqual(element, other.element)
    }

    private static func focus(in pid: pid_t) throws -> CFTypeRef? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        return try attribute(app, kAXFocusedWindowAttribute)
    }

    static func focused(pid: pid_t, bundle: String) throws -> DesktopWindow? {
        // Snapshot focus before collecting Space-visible windows. Never use the
        // first standard window as a fallback for a sheet or missing focus.
        guard let focused = try focus(in: pid) else { return nil }
        return try current([pid: bundle]).first { CFEqual($0.element, focused) }
    }

    func isFocused(in pid: pid_t) throws -> Bool {
        guard let focused = try Self.focus(in: pid) else { return false }
        return CFEqual(focused, element)
    }

    var observedFrame: CGRect? { try? Self.frame(of: element) }

    func matches(_ target: CGRect) -> Bool {
        observedFrame.map { Self.closeEnough($0, target) } ?? false
    }

    static func canTile(from current: CGRect, to target: CGRect, resizable: Bool) -> Bool {
        resizable || current.size == target.size
    }

    func apply(_ target: CGRect, tiling: Bool = false) {
        // An unreadable window during restore is counted as a failure on verification.
        let canResize: Bool
        do {
            guard let current = try Self.frame(of: element), !Self.closeEnough(current, target),
                  try Self.attribute(element, kAXMinimizedAttribute) as? Bool == false,
                  try Self.attribute(element, "AXFullScreen") as? Bool != true else { return }
            canResize = try Self.settable(element, kAXSizeAttribute)
            if tiling && !Self.canTile(from: current, to: target, resizable: canResize) { return }
        } catch { return }
        var origin = target.origin
        var size = target.size
        guard let position = AXValueCreate(.cgPoint, &origin) else { return }
        let dimensions = canResize ? AXValueCreate(.cgSize, &size) : nil
        // Shrink before crossing displays to avoid clamping against the destination edge.
        if let dimensions, size.width < info.frame.width || size.height < info.frame.height {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, dimensions)
        }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        if let dimensions, !matches(target) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, dimensions)
            // Resizing may re-anchor the window or clamp it on a smaller display.
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        }
    }
}
