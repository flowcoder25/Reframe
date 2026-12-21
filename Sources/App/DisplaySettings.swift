import SwiftUI

struct DisplaySettings: View {
    @ObservedObject var editor: DisplayEditor
    private var panels: [DisplayPanel] { editor.draft.panels }

    private func title(_ index: Int) -> String {
        guard panels.indices.contains(index) else { return "" }
        return "\(index + 1) · \(panels[index].name)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if panels.indices.contains(editor.selected) {
                VStack(alignment: .leading, spacing: 14) {
                    diagram.frame(height: 132)
                    controls(panels[editor.selected])
                    Divider()
                    HStack {
                        TextField("화면 설정 이름", text: $editor.name)
                            .textFieldStyle(.roundedBorder)
                        Button("설정 저장") { editor.save() }.disabled(!editor.saveEnabled)
                        Menu("불러오기") {
                            ForEach(editor.presets.keys.sorted(), id: \.self) { title in
                                Button(title) { editor.load(title) }
                            }
                        }.fixedSize().disabled(editor.presets.isEmpty)
                    }
                }.disabled(editor.deadline != nil)
            }
            Divider()
            if let deadline = editor.deadline {
                if !editor.message.isEmpty {
                    Text(editor.message).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let remaining = max(0, Int(ceil(deadline.timeIntervalSince(context.date))))
                        Text("\(remaining)초 후 이전 설정으로 돌아갑니다.").monospacedDigit()
                    }
                    Spacer()
                    Button("되돌리기") { editor.finish(keep: false) }.keyboardShortcut(.cancelAction)
                    Button("로그아웃까지 유지") { editor.finish(keep: true) }.buttonStyle(.borderedProminent)
                        .disabled(!editor.message.isEmpty)
                }
            } else {
                HStack {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("새로고침") { editor.reload() }
                    Button("15초 시험 적용") { editor.preview() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!editor.changed || !editor.draft.valid)
                }
            }
        }.padding(20).frame(width: 534)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            editor.checkForChanges()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            editor.cancelPreview()
        }
    }

    private var status: String {
        if !panels.isEmpty && !editor.draft.valid { return DisplayFailure.invalid.localizedDescription }
        return editor.message.isEmpty ? "macOS에서 지원하는 모드만 표시합니다." : editor.message
    }

    private func controls(_ panel: DisplayPanel) -> some View {
        let resolution = panel.mode.resolution
        let rates = panel.options(for: resolution)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("화면", selection: Binding(get: { editor.selected }, set: { editor.select($0) })) {
                    ForEach(panels.indices, id: \.self) { i in Text(title(i)).tag(i) }
                }
                Button(panel.origin == .zero ? "주 화면" : "주 화면으로 지정") {
                    editor.draft.makeMain(editor.selected)
                }.disabled(panel.origin == .zero)
            }
            HStack {
                Picker("해상도", selection: Binding(get: { resolution }, set: { choice in
                    let options = panel.options(for: choice)
                    if let mode = options.first(where: { $0.rate == panel.mode.rate }) ?? options.first {
                        editor.draft.change(editor.selected, to: mode)
                    }
                })) {
                    ForEach(panel.resolutions, id: \.self) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                Picker("주사율", selection: Binding(get: { panel.mode }, set: { mode in
                    editor.draft.change(editor.selected, to: mode)
                })) {
                    ForEach(rates, id: \.self) { mode in Text(mode.rateLabel).tag(mode) }
                }.frame(width: 158).disabled(rates.count < 2)
            }
            Text("렌더링 \(String(resolution.pixelsWide)) × \(String(resolution.pixelsHigh)) px  ·  위치 (\(Int(panel.origin.x)), \(Int(panel.origin.y)))")
                .font(.callout).foregroundStyle(.secondary)
            if panels.count > 1 {
                HStack {
                    Picker("기준 화면", selection: $editor.reference) {
                        ForEach(panels.indices.filter { $0 != editor.selected }, id: \.self) { i in
                            Text(title(i)).tag(i)
                        }
                    }
                    ForEach(DisplayPlan.Side.allCases, id: \.self) { side in
                        Button(side.rawValue) {
                            editor.draft.place(editor.selected, side, of: editor.reference)
                        }
                    }
                }
            }
        }
    }

    private var diagram: some View {
        GeometryReader { proxy in
            let snapshot = panels
            let bounds = snapshot.reduce(CGRect.null) { $0.union($1.frame) }
            let scale = min((proxy.size.width - 24) / max(bounds.width, 1),
                            (proxy.size.height - 24) / max(bounds.height, 1))
            ForEach(snapshot.indices, id: \.self) { i in
                let rect = snapshot[i].frame
                let active = editor.selected == i
                Button { editor.select(i) } label: {
                    Text(String(i + 1)).font(.headline).foregroundStyle(.white)
                        .frame(width: max(1, rect.width * scale - 5), height: max(1, rect.height * scale - 5))
                        .background((active ? Color.blue : Color.indigo.opacity(0.65)).gradient)
                        .overlay(alignment: .top) {
                            if rect.origin == .zero { Color.white.opacity(0.8).frame(height: 3) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: active ? 2 : 0))
                }
                .buttonStyle(.plain).help(title(i)).accessibilityLabel(title(i))
                .position(x: proxy.size.width / 2 + (rect.midX - bounds.midX) * scale,
                          y: proxy.size.height / 2 + (rect.midY - bounds.midY) * scale)
            }
        }
        .background(Color(red: 0.06, green: 0.12, blue: 0.21).gradient, in: RoundedRectangle(cornerRadius: 12))
    }
}
