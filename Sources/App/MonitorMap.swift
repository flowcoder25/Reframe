import SwiftUI

struct MonitorMap: View {
    let screens: [Screen]
    var windows: [Placement] = []
    var compact = false

    var body: some View {
        Canvas { context, size in
            let bounds = screens.reduce(CGRect.null) { $0.union($1.frame) }
            guard !bounds.isEmpty else { return }
            let border: CGFloat = compact ? 3 : 15
            let foot: CGFloat = compact ? 2 : 10
            let scale = min((size.width - 2 * border) / bounds.width,
                            (size.height - 2 * border - foot) / bounds.height)
            let origin = CGPoint(x: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
                                 y: (size.height - foot - bounds.height * scale) / 2 - bounds.minY * scale)
            if !compact {
                var dots = Path()
                for x in stride(from: 6.0, to: size.width, by: 12) {
                    for y in stride(from: 6.0, to: size.height, by: 12) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.3, height: 1.3))
                    }
                }
                context.fill(dots, with: .color(.white.opacity(0.15)))
            }
            for screen in screens {
                let rect = CGRect(x: origin.x + screen.frame.minX * scale,
                                  y: origin.y + screen.frame.minY * scale,
                                  width: screen.frame.width * scale, height: screen.frame.height * scale)
                    .insetBy(dx: compact ? 0.7 : 3, dy: compact ? 0.7 : 3)
                guard rect.width > 0, rect.height > 0 else { continue }
                let main = screen.frame.origin == .zero
                let radius: CGFloat = compact ? 1.3 : 4
                let path = Path(roundedRect: rect, cornerRadius: radius)
                let mint = Color(red: 0.21, green: 0.93, blue: 0.84)
                let sea = Color(red: 0.07, green: 0.35, blue: 0.8)
                let colors = main ? [mint, sea] : [Color.cyan, Color.indigo]
                context.fill(path, with: .linearGradient(Gradient(colors: colors), startPoint: rect.origin,
                                                        endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                context.stroke(path, with: .color(.white.opacity(0.72)), lineWidth: compact ? 0.5 : 1)
                if compact {
                    var inside = context
                    inside.clip(to: path)
                    for window in windows.filter({ $0.screenID == screen.id }).prefix(10) {
                        let r = window.relative
                        let v = screen.visible
                        let frame = CGRect(x: origin.x + (v.minX + r.minX * v.width) * scale,
                                           y: origin.y + (v.minY + r.minY * v.height) * scale,
                                           width: r.width * v.width * scale, height: r.height * v.height * scale)
                        let shape = Path(roundedRect: frame.insetBy(dx: 0.6, dy: 0.6), cornerRadius: 0.7)
                        inside.fill(shape, with: .color(.white.opacity(0.56)))
                        inside.stroke(shape, with: .color(.black.opacity(0.45)), lineWidth: 0.5)
                    }
                } else {
                    func bar(_ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ opacity: Double) {
                        let r = CGRect(x: rect.midX - width / 2, y: y, width: width, height: height)
                        context.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(.white.opacity(opacity)))
                    }
                    if main {
                        bar(rect.minY + 2, rect.width - 5, 2, 0.82)
                        bar(rect.maxY - 6, rect.width * 0.43, 4, 0.72)
                    }
                    if screen.builtIn {
                        bar(rect.maxY + 2, rect.width + 5, 2.4, 0.85)
                    } else if !screen.name.localizedCaseInsensitiveContains("iPad") {
                        bar(rect.maxY + 1, rect.width * 0.12, 6, 0.52)
                        bar(rect.maxY + 7, rect.width * 0.32, 2, 0.85)
                    }
                }
            }
        }
        .background(LinearGradient(colors: [Color(red: 0.08, green: 0.17, blue: 0.26),
                                             Color(red: 0.04, green: 0.07, blue: 0.15)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: compact ? 6 : 13))
        .accessibilityLabel(screens.map(\.name).joined(separator: ", "))
    }
}
