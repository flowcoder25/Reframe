import CoreGraphics
import Foundation

struct DisplayMode: Hashable, Codable {
    struct Resolution: Hashable, Codable {
        let width, height, pixelsWide, pixelsHigh: Int
        var highDensity: Bool { pixelsWide > width && pixelsHigh > height }
        var label: String { "\(width) × \(height) · \(highDensity ? "HiDPI" : "일반")" }
    }
    let resolution: Resolution
    let rate: Double
    let number: Int32
    var rateLabel: String {
        rate > 0 ? rate.formatted(.number.precision(.fractionLength(0...3))) + " Hz" : "시스템 기본값"
    }
}

struct DisplayPanel: Identifiable {
    let id: String
    let number: UInt32
    let name: String
    let modes: [DisplayMode]
    var mode: DisplayMode
    var origin: CGPoint
    var frame: CGRect {
        CGRect(origin: origin, size: CGSize(width: mode.resolution.width, height: mode.resolution.height))
    }

    var resolutions: [DisplayMode.Resolution] {
        Set(modes.map(\.resolution)).sorted {
            ($0.width, $0.height, $0.pixelsWide, $0.pixelsHigh) >
            ($1.width, $1.height, $1.pixelsWide, $1.pixelsHigh)
        }
    }

    func options(for resolution: DisplayMode.Resolution) -> [DisplayMode] {
        // Identical timings may have several native IDs. Keep the live variant when possible.
        var rates: Set<Double> = []
        return ([mode] + modes).filter { $0.resolution == resolution && rates.insert($0.rate).inserted }
            .sorted { $0.rate > $1.rate }
    }
}

enum DisplayFailure: LocalizedError {
    case unavailable, mirrored, stale, invalid, rejected, adjusted, rollback, expired, unverified
    var errorDescription: String? {
        switch self {
        case .expired: return "시간이 지나 이전 설정으로 되돌렸어요."
        case .unverified: return "로그인 세션에 적용된 설정을 확인하지 못했어요. 시스템 설정에서 확인해 주세요."
        case .unavailable: return "화면 정보를 읽을 수 없어요. 연결을 확인하고 새로고침해 주세요."
        case .mirrored: return "미러링 중인 화면은 시스템 설정에서 미러링을 해제한 후 조정해 주세요."
        case .stale: return "화면 구성이나 지원 모드가 달라졌어요. 새로고침해 주세요."
        case .invalid: return "화면이 겹치지 않고 가장자리가 서로 닿도록 배치해 주세요."
        case .rejected: return "macOS에서 변경을 거부했어요. 전체 화면 앱을 닫거나 다른 모드를 선택해 주세요."
        case .adjusted: return "macOS에서 요청과 다른 구성을 적용해 이전 설정으로 되돌렸어요."
        case .rollback: return "이전 설정을 복원하지 못했어요. Reframe Preview를 종료하고 시스템 설정에서 확인해 주세요."
        }
    }
}

struct DisplayPlan {
    enum Side: String, CaseIterable { case left = "왼쪽", right = "오른쪽", above = "위", below = "아래" }

    struct Setting: Equatable, Codable {
        let mode: DisplayMode
        let origin: CGPoint
    }
    typealias Preset = [String: Setting]
    var panels: [DisplayPanel]
    var settings: Preset {
        Dictionary(uniqueKeysWithValues: panels.map { ($0.id, Setting(mode: $0.mode, origin: $0.origin)) })
    }

    func sameHardware(as other: Self) -> Bool {
        panels.count == other.panels.count && panels.allSatisfy { p in
            other.panels.contains { $0.id == p.id && $0.number == p.number }
        }
    }

    func loading(_ preset: Preset) throws -> Self {
        guard preset.count == panels.count else { throw DisplayFailure.stale }
        var next = self
        for i in panels.indices {
            guard let value = preset[panels[i].id], panels[i].modes.contains(value.mode) else {
                throw DisplayFailure.stale
            }
            next.panels[i].mode = value.mode
            next.panels[i].origin = value.origin
        }
        guard next.valid else { throw DisplayFailure.invalid }
        return next
    }

    var valid: Bool {
        guard panels.filter({ $0.origin == .zero }).count == 1 else { return false }
        for i in panels.indices {
            let p = panels[i]
            guard Int32(exactly: p.origin.x) != nil, Int32(exactly: p.origin.y) != nil,
                  !p.frame.isEmpty, p.modes.contains(p.mode),
                  !panels.prefix(i).contains(where: { !$0.frame.intersection(p.frame).isEmpty })
            else { return false }
        }
        return edges().count == panels.count - 1
    }

    // Build a spanning tree of shared edges. A corner alone is not traversable.
    private func edges() -> [(Int, Int, Side)] {
        guard let main = panels.firstIndex(where: { $0.origin == .zero }) else { return [] }
        var queue = [main]
        var edges: [(Int, Int, Side)] = []
        while !queue.isEmpty {
            let i = queue.removeFirst()
            let a = panels[i].frame
            for j in panels.indices where j != main && !edges.contains(where: { $0.1 == j }) {
                let b = panels[j].frame
                let side: Side
                if min(a.maxY, b.maxY) > max(a.minY, b.minY), a.maxX == b.minX || b.maxX == a.minX {
                    side = a.maxX == b.minX ? .right : .left
                } else if min(a.maxX, b.maxX) > max(a.minX, b.minX), a.maxY == b.minY || b.maxY == a.minY {
                    side = a.maxY == b.minY ? .below : .above
                } else { continue }
                edges.append((i, j, side))
                queue.append(j)
            }
        }
        return edges
    }

    mutating func makeMain(_ index: Int) {
        guard panels.indices.contains(index) else { return }
        let offset = panels[index].origin
        for i in panels.indices {
            panels[i].origin.x -= offset.x
            panels[i].origin.y -= offset.y
        }
    }

    mutating func place(_ index: Int, _ side: Side, of reference: Int) {
        guard index != reference, panels.indices.contains(index), panels.indices.contains(reference) else { return }
        let main = panels.firstIndex { $0.origin == .zero }
        let a = panels[reference].frame
        let b = panels[index].frame
        switch side {
        case .left: panels[index].origin = CGPoint(x: a.minX - b.width, y: a.minY)
        case .right: panels[index].origin = CGPoint(x: a.maxX, y: a.minY)
        case .above: panels[index].origin = CGPoint(x: a.minX, y: a.minY - b.height)
        case .below: panels[index].origin = CGPoint(x: a.minX, y: a.maxY)
        }
        if main == index { makeMain(index) }
    }

    mutating func change(_ index: Int, to mode: DisplayMode) {
        guard panels.indices.contains(index), panels[index].modes.contains(mode) else { return }
        let before = self
        panels[index].mode = mode
        guard panels[index].frame.size != before.panels[index].frame.size else { return }
        for (i, j, side) in before.edges() {
            let a = before.panels[i].frame, b = before.panels[j].frame
            let parent = panels[i].frame, child = panels[j].frame
            place(j, side, of: i)
            // Preserve bottom/right alignment, otherwise keep the previous offset if possible.
            switch side {
            case .left, .right:
                let dy = a.minY != b.minY && a.maxY == b.maxY ? parent.height - child.height : b.minY - a.minY
                panels[j].origin.y += min(parent.height - 1, max(1 - child.height, dy))
            case .above, .below:
                let dx = a.minX != b.minX && a.maxX == b.maxX ? parent.width - child.width : b.minX - a.minX
                panels[j].origin.x += min(parent.width - 1, max(1 - child.width, dx))
            }
        }
    }
}
