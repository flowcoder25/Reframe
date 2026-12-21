import SwiftUI

struct DeskView: View {
    @ObservedObject var desk: Desk
    struct Change: Identifiable {
        let layout: Layout
        let delete: Bool
        var id: UUID { layout.id }
    }
    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Reframe Preview"
    }
    private var permission: String {
        if #available(macOS 27, *) { return "기기 제어 및 데이터 접근" }
        return "손쉬운 사용"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(appName).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Text("디스플레이 \(desk.screens.count)대 연결됨")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power").frame(width: 24, height: 24)
                }.buttonStyle(.plain).foregroundStyle(.secondary).help("\(appName) 종료").accessibilityLabel("\(appName) 종료")
            }
            MonitorMap(screens: desk.screens).frame(height: 108)
            HStack {
                Button { DisplaySettingsWindow.shared.show() } label: {
                    Label("디스플레이 설정", systemImage: "display.2")
                        .frame(maxWidth: .infinity)
                }
                TileMenu(desk: desk)
            }.controlSize(.regular)
            if !desk.trusted {
                VStack(alignment: .leading, spacing: 6) {
                    Label("창을 배치하려면 권한이 필요해요", systemImage: "lock")
                        .fontWeight(.semibold)
                    Text("시스템 설정의 ‘\(permission)’에서 ‘\(appName)’를 허용해 주세요.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("시스템 설정 열기") { MacDesktop.requestAccess() }
                        .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 4)
                }
            } else {
                HStack(spacing: 10) {
                    TextField("배치 이름", text: $desk.name)
                        .textFieldStyle(.roundedBorder).disabled(!desk.canCapture)
                    Button("현재 배치 저장") {
                        let title = desk.trimmed
                        if let old = desk.layouts.first(where: { $0.name == title }) {
                            desk.confirmation = Change(layout: old, delete: false)
                        } else { desk.capture(title, replacing: nil) }
                    }.buttonStyle(.borderedProminent).disabled(!desk.canCapture || desk.trimmed.isEmpty)
                }.controlSize(.large)
            }
            if let message = desk.readError ?? (desk.feedback.isEmpty ? nil : desk.feedback) {
                HStack {
                    if desk.busy { ProgressView().controlSize(.small) }
                    Text(message).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            HStack {
                Text("저장한 배치").fontWeight(.semibold)
                Text("\(desk.layouts.count)").foregroundStyle(.secondary)
            }
            if desk.layouts.isEmpty {
                if desk.readError == nil {
                    Text("현재 배치를 저장하면 여기에서 다시 적용할 수 있어요.")
                        .font(.callout).foregroundStyle(.secondary).padding(.bottom, 4)
                }
            } else if desk.layouts.count > 3 {
                ScrollView { rows }.frame(height: 171)
            } else {
                rows
            }
        }
        .padding(18).frame(width: 370).fixedSize(horizontal: false, vertical: true)
        .alert(item: $desk.confirmation) { change in
            let verb = change.delete ? "삭제" : "덮어쓰기"
            let action = {
                if change.delete { desk.remove(change.layout) }
                else { desk.capture(change.layout.name, replacing: change.layout) }
            }
            return Alert(title: Text("‘\(change.layout.name)’ 배치를 \(change.delete ? "삭제할까요?" : "현재 배치로 바꿀까요?")"),
                         message: Text("기존 배치는 되돌릴 수 없어요."),
                         primaryButton: .cancel(Text("취소")),
                         secondaryButton: .destructive(Text(verb), action: action))
        }
    }

    private var rows: some View {
        let automaticID = desk.automaticLayout?.id
        return VStack(spacing: 0) {
            ForEach(desk.layouts) { layout in
                let matches = LayoutEngine.matches(layout, screens: desk.screens)
                HStack(spacing: 10) {
                    MonitorMap(screens: layout.screens, windows: layout.windows, compact: true)
                        .frame(width: 73, height: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(layout.name).fontWeight(.medium).lineLimit(1).help(layout.name)
                            if automaticID == layout.id {
                                Text("자동").font(.caption2).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule()).fixedSize()
                            }
                        }
                        Text("창 \(layout.windows.count)개 · \(matches ? "화면 \(layout.screens.count)대" : "화면 구성 다름")")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("적용") { desk.restore(layout) }
                        .disabled(!matches || !desk.canCapture)
                    Menu {
                        if matches && automaticID != layout.id {
                            Button("자동 적용으로 지정") { desk.prefer(layout) }
                        }
                        Button("현재 배치로 덮어쓰기…") { desk.confirmation = Change(layout: layout, delete: false) }
                            .disabled(!desk.canCapture)
                        Button("삭제…", role: .destructive) { desk.confirmation = Change(layout: layout, delete: true) }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 16))
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .disabled(desk.busy).accessibilityLabel("\(layout.name) 관리")
                }.frame(height: 57)
            }
        }
    }
}
