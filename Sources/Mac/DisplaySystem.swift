import AppKit

private extension DisplayMode {
    init(_ mode: CGDisplayMode) {
        self.init(resolution: .init(width: mode.width, height: mode.height,
                                    pixelsWide: mode.pixelWidth, pixelsHigh: mode.pixelHeight),
                  rate: mode.refreshRate, number: mode.ioDisplayModeID)
    }
}

@MainActor
enum DisplaySystem {
    private static func modes(_ id: CGDirectDisplayID) throws -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] else {
            throw DisplayFailure.unavailable
        }
        return modes.filter {
            $0.isUsableForDesktopGUI() && $0.width > 0 && $0.height > 0 &&
            $0.pixelWidth > 0 && $0.pixelHeight > 0 && $0.refreshRate.isFinite && $0.refreshRate >= 0
        }
    }

    static func read() throws -> DisplayPlan {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            throw DisplayFailure.unavailable
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count) + 1)
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success,
              count > 0, Int(count) == ids.count - 1 else { throw DisplayFailure.stale }
        var names = [UInt32: String]()
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber {
                names[number.uint32Value] = screen.localizedName
            }
        }
        var unique = Set<String>()
        let panels = try ids.prefix(Int(count)).map { id -> DisplayPanel in
            guard CGDisplayIsInMirrorSet(id) == 0 else { throw DisplayFailure.mirrored }
            guard CGDisplayIsActive(id) != 0, let current = CGDisplayCopyDisplayMode(id),
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
            else { throw DisplayFailure.unavailable }
            let key = CFUUIDCreateString(nil, uuid) as String
            let choices = try modes(id).map(DisplayMode.init)
            let mode = DisplayMode(current)
            let bounds = CGDisplayBounds(id)
            guard unique.insert(key).inserted, choices.contains(mode),
                  bounds.size == CGSize(width: current.width, height: current.height)
            else { throw DisplayFailure.unavailable }
            return DisplayPanel(id: key, number: id, name: names[id] ?? "디스플레이 \(id)",
                                modes: choices, mode: mode, origin: bounds.origin)
        }
        return DisplayPlan(panels: panels)
    }

    static func write(from expected: DisplayPlan, to target: DisplayPlan, session: Bool) throws {
        let current = try read()
        guard current.sameHardware(as: expected), current.settings == expected.settings,
              current.sameHardware(as: target) else { throw DisplayFailure.stale }
        let checked = try current.loading(target.settings)
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {
            throw DisplayFailure.rejected
        }
        var submitted = false
        defer { if !submitted { CGCancelDisplayConfiguration(config) } }
        for panel in checked.panels {
            guard let mode = try modes(panel.number).first(where: { DisplayMode($0) == panel.mode }) else {
                throw DisplayFailure.stale
            }
            guard CGConfigureDisplayWithDisplayMode(config, panel.number, mode, nil) == .success else {
                throw DisplayFailure.rejected
            }
        }
        for panel in checked.panels {
            guard CGConfigureDisplayOrigin(config, panel.number, Int32(panel.origin.x),
                                           Int32(panel.origin.y)) == .success else {
                throw DisplayFailure.rejected
            }
        }
        submitted = true
        let scope: CGConfigureOption = session ? .forSession : .forAppOnly
        guard CGCompleteDisplayConfiguration(config, scope) == .success else { throw DisplayFailure.rejected }
    }
}

@MainActor
final class DisplayTrial {
    typealias Read = @MainActor () throws -> DisplayPlan
    typealias Write = @MainActor (DisplayPlan, DisplayPlan, Bool) throws -> Void
    let read: Read
    private let write: Write
    private var pending: (before: DisplayPlan, target: DisplayPlan, deadline: ContinuousClock.Instant)?
    private var timeout: Task<Void, Never>?
    private let duration: Duration
    var active: Bool { pending != nil }

    init(read: @escaping Read = { try DisplaySystem.read() },
         write: @escaping Write = { try DisplaySystem.write(from: $0, to: $1, session: $2) },
         duration: Duration = .seconds(15)) {
        self.read = read
        self.write = write
        self.duration = duration
    }

    func preview(from before: DisplayPlan, to target: DisplayPlan,
                 expired: @escaping @MainActor (Error?) -> Void) throws {
        guard !active, before.valid, before.sameHardware(as: target),
              before.settings != target.settings else { throw DisplayFailure.stale }
        let live = try read()
        guard live.sameHardware(as: before), live.settings == before.settings else { throw DisplayFailure.stale }
        let checked = try live.loading(target.settings)
        try write(live, checked, false)
        let limit = ContinuousClock.now.advanced(by: duration)
        pending = (live, checked, limit)
        timeout = Task { [self] in
            do { try await Task.sleep(until: limit, clock: .continuous) } catch { return }
            // Keep ownership of the trial through transient wake and mode-switch failures.
            // Each attempt consumes its own snapshot. A manual finish cancels this task.
            for attempt in 0...4 {
                guard !Task.isCancelled, active else { return }
                do {
                    try finish(keep: false)
                    expired(nil)
                    return
                } catch {
                    guard active, attempt < 4 else {
                        clear()
                        expired(error)
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
            }
        }
        // CoreGraphics can adjust proposed origins. Never confirm a different layout.
        if let actual = try? read(), actual.valid, actual.sameHardware(as: live),
           actual.settings != checked.settings {
            pending = (live, actual, limit)
            try restore(actual, live)
            clear()
            throw DisplayFailure.adjusted
        }
    }

    private func clear() {
        timeout?.cancel()
        timeout = nil
        pending = nil
    }

    func finish(keep: Bool) throws {
        guard let (before, target, deadline) = pending else { return }
        guard let actual = try? read() else { throw DisplayFailure.rollback }
        guard actual.sameHardware(as: before) else {
            clear()
            throw DisplayFailure.stale
        }
        guard actual.valid else { throw DisplayFailure.rollback }
        guard actual.settings == target.settings else {
            clear()
            if !keep && actual.settings == before.settings { return }
            throw DisplayFailure.stale
        }
        guard keep, ContinuousClock.now < deadline else {
            try restore(actual, before)
            clear()
            if keep { throw DisplayFailure.expired }
            return
        }
        do { try write(actual, target, true) }
        catch {
            try restore(actual, before)
            clear()
            throw error
        }
        clear()
        // Once the session write succeeds an app-only rollback would be lost on quit.
        guard let confirmed = try? read(), confirmed.sameHardware(as: target) else {
            throw DisplayFailure.unverified
        }
        guard confirmed.settings == target.settings else {
            do { try write(confirmed, before, true) }
            catch { throw DisplayFailure.unverified }
            guard let restored = try? read(), restored.sameHardware(as: before),
                  restored.settings == before.settings else { throw DisplayFailure.unverified }
            throw DisplayFailure.adjusted
        }
    }

    private func restore(_ actual: DisplayPlan, _ before: DisplayPlan) throws {
        do {
            try write(actual, before, false)
            let restored = try read()
            guard restored.sameHardware(as: before), restored.settings == before.settings
            else { throw DisplayFailure.rollback }
        } catch { throw DisplayFailure.rollback }
    }
}
