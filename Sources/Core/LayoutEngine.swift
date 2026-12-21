import CoreGraphics
import Foundation

enum LayoutError: LocalizedError {
    case invalid, empty, missing, mismatch, read, write, conflict

    var errorDescription: String? {
        switch self {
        case .invalid: return "배치 정보가 올바르지 않습니다. 화면 구성과 배치 이름을 확인해 주세요."
        case .empty: return "저장할 창이 없습니다. 창을 열고 다시 시도해 주세요."
        case .missing: return "복원할 창이 없습니다. 저장한 앱의 창을 열어 주세요."
        case .mismatch: return "저장한 화면 구성과 다르거나 화면을 구분할 수 없습니다. 연결과 배열을 확인해 주세요."
        case .read: return "저장된 배치를 읽을 수 없습니다. layouts.json 파일과 접근 권한을 확인해 주세요."
        case .conflict: return "다른 곳에서 배치를 변경하고 있습니다. 최신 목록을 확인한 뒤 다시 시도해 주세요."
        case .write: return "배치를 저장할 수 없습니다. 저장 공간과 접근 권한을 확인해 주세요."
        }
    }
}

private extension CGRect {
    var usable: Bool {
        // Reject non-finite and implausible values before scaling or passing them to AX.
        [origin.x, origin.y, size.width, size.height].allSatisfy { abs($0) < 1_000_000 }
            && size.width > 0 && size.height > 0
    }

    func normalized(in bounds: CGRect) -> CGRect {
        CGRect(x: (minX - bounds.minX) / bounds.width, y: (minY - bounds.minY) / bounds.height,
               width: width / bounds.width, height: height / bounds.height)
    }

    func restored(in bounds: CGRect) -> CGRect {
        let w = min(bounds.width, max(1, (width * bounds.width).rounded()))
        let h = min(bounds.height, max(1, (height * bounds.height).rounded()))
        let x = (bounds.minX + minX * bounds.width).rounded()
        let y = (bounds.minY + minY * bounds.height).rounded()
        return CGRect(x: min(max(x, bounds.minX), bounds.maxX - w),
                      y: min(max(y, bounds.minY), bounds.maxY - h), width: w, height: h)
    }

    func gap(to frame: CGRect) -> CGFloat {
        let dx = max(0, minX - frame.maxX, frame.minX - maxX)
        let dy = max(0, minY - frame.maxY, frame.minY - maxY)
        return dx * dx + dy * dy
    }

    func overlap(with frame: CGRect) -> CGFloat {
        let common = intersection(frame)
        return common.isNull ? 0 : common.width * common.height
    }
}

enum LayoutEngine {
    private static func validScreens(_ screens: [Screen]) -> Bool {
        !screens.isEmpty && Set(screens.map(\.id)).count == screens.count && screens.allSatisfy {
            !$0.id.isEmpty && $0.frame.usable && $0.visible.usable && $0.frame.contains($0.visible)
        }
    }

    static func valid(_ layout: Layout) -> Bool {
        let ids = Set(layout.screens.map(\.id))
        return validScreens(layout.screens) && !layout.windows.isEmpty &&
            !layout.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            layout.windows.allSatisfy {
                !$0.bundleID.isEmpty && ids.contains($0.screenID) && $0.relative.usable
            }
    }

    static func capture(name: String, screens: [Screen], windows: [WindowInfo]) throws -> Layout {
        guard validScreens(screens) else { throw LayoutError.invalid }
        guard !windows.isEmpty else { throw LayoutError.empty }
        let placements = try windows.map { window -> Placement in
            guard window.frame.usable, let screen = screens.max(by: {
                let lhs = window.frame.overlap(with: $0.frame)
                let rhs = window.frame.overlap(with: $1.frame)
                if lhs != rhs { return lhs < rhs }
                return window.frame.gap(to: $0.frame) > window.frame.gap(to: $1.frame)
            }) else { throw LayoutError.invalid }
            return Placement(bundleID: window.bundleID, titleKey: window.titleKey, screenID: screen.id,
                             relative: window.frame.normalized(in: screen.visible))
        }
        let layout = Layout(id: UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            date: Date(), screens: screens, windows: placements)
        guard valid(layout) else { throw LayoutError.invalid }
        return layout
    }

    static func matches(_ layout: Layout, screens: [Screen]) -> Bool {
        mapping(layout.screens, screens) != nil
    }

    private static func mapping(_ saved: [Screen], _ live: [Screen]) -> [String: Screen]? {
        guard saved.count == live.count, validScreens(saved), validScreens(live) else { return nil }
        var remaining = live
        var result = [String: Screen]()

        // Reserve strong identities first, even if a weaker candidate occurs earlier.
        func pairUnique(_ compatible: (Screen, Screen) -> Bool) {
            for old in saved where result[old.id] == nil {
                let candidates = remaining.filter { compatible(old, $0) }
                guard candidates.count == 1, let match = candidates.first,
                      saved.filter({ result[$0.id] == nil && compatible($0, match) }).count == 1
                else { continue }
                result[old.id] = match
                remaining.removeAll { $0.id == match.id }
            }
        }
        func compatible(_ a: Screen, _ b: Screen) -> Bool {
            a.builtIn == b.builtIn && (a.serial == nil || b.serial == nil || a.serial == b.serial)
        }
        pairUnique { old, live in
            // External display IDs can be reused when the serial is unavailable.
            guard compatible(old, live), !old.id.hasPrefix("volatile:"), old.id == live.id else { return false }
            return old.builtIn || (old.serial != nil && old.serial == live.serial)
                || old.model.isEmpty || live.model.isEmpty || old.model == live.model
        }
        pairUnique { compatible($0, $1) && !$0.model.isEmpty && $0.model == $1.model &&
            $0.serial != nil && $0.serial == $1.serial }
        pairUnique { compatible($0, $1) && $0.builtIn }

        func sameType(_ a: Screen, _ b: Screen) -> Bool {
            compatible(a, b) && a.model == b.model && a.name == b.name && !a.name.isEmpty
        }
        pairUnique(sameType)

        // For identical displays without unique IDs, use spatial order only if the
        // same axis separates all members before and after reconnection.
        while let old = saved.first(where: { result[$0.id] == nil }) {
            let group = saved.filter { result[$0.id] == nil && sameType(old, $0) }
            let candidates = remaining.filter { sameType(old, $0) }
            guard group.count > 1, group.count == candidates.count else { return nil }
            func ordered(_ screens: [Screen], horizontal: Bool) -> [Screen]? {
                func start(_ s: Screen) -> CGFloat { horizontal ? s.frame.minX : s.frame.minY }
                func end(_ s: Screen) -> CGFloat { horizontal ? s.frame.maxX : s.frame.maxY }
                let sorted = screens.sorted { start($0) < start($1) }
                return zip(sorted, sorted.dropFirst()).allSatisfy { end($0) <= start($1) } ? sorted : nil
            }
            var pairs: [String: Screen]?
            for horizontal in [true, false] {
                guard let before = ordered(group, horizontal: horizontal),
                      let after = ordered(candidates, horizontal: horizontal) else { continue }
                var proposed = [String: Screen]()
                for (a, b) in zip(before, after) {
                    guard sameType(a, b) else { return nil }
                    proposed[a.id] = b
                }
                if let pairs, pairs != proposed { return nil }
                pairs = proposed
            }
            guard let pairs else { return nil }
            result.merge(pairs) { _, new in new }
            remaining.removeAll { candidates.contains($0) }
        }
        return result
    }

    static func moves(for layout: Layout, screens: [Screen], windows: [WindowInfo]) throws -> [Move] {
        guard valid(layout) else { throw LayoutError.invalid }
        guard let map = mapping(layout.screens, screens) else { throw LayoutError.mismatch }
        let live = windows.indices.filter { windows[$0].frame.usable }
        var used = Set<Int>()
        var assigned = [Int: Move]()
        // Reserve exact titles first. Rank pairs across all unassigned slots so
        // an earlier, closed window cannot claim a later window already in place.
        for exact in [true, false] {
            var pairs: [(distance: CGFloat, slot: Int, move: Move)] = []
            for (slot, placement) in layout.windows.enumerated() where assigned[slot] == nil {
                guard let target = map[placement.screenID] else { throw LayoutError.invalid }
                let frame = placement.relative.restored(in: target.visible)
                for index in live where !used.contains(index) {
                    let window = windows[index]
                    guard window.bundleID == placement.bundleID else { continue }
                    if exact && (placement.titleKey.isEmpty || window.titleKey != placement.titleKey) {
                        continue
                    }
                    let current = window.frame
                    let distance = abs(current.midX - frame.midX) + abs(current.midY - frame.midY) +
                        abs(current.width - frame.width) + abs(current.height - frame.height)
                    pairs.append((distance, slot, Move(index: index, frame: frame)))
                }
            }
            // Stable sorting breaks ties in capture order, then live window order.
            pairs.sort { $0.distance < $1.distance }
            for pair in pairs where assigned[pair.slot] == nil {
                if used.insert(pair.move.index).inserted {
                    assigned[pair.slot] = pair.move
                }
            }
        }
        guard !assigned.isEmpty else { throw LayoutError.missing }
        return layout.windows.indices.compactMap { assigned[$0] }
    }
}
