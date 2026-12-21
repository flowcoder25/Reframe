import Carbon.HIToolbox
import SwiftUI

extension TileAction {
    var shortcut: (title: String, key: Int, symbol: String) {
        switch self {
        case .left: return ("왼쪽 절반", kVK_LeftArrow, "←")
        case .right: return ("오른쪽 절반", kVK_RightArrow, "→")
        case .top: return ("위쪽 절반", kVK_UpArrow, "↑")
        case .bottom: return ("아래쪽 절반", kVK_DownArrow, "↓")
        case .topLeft: return ("왼쪽 위", kVK_ANSI_U, "U")
        case .topRight: return ("오른쪽 위", kVK_ANSI_I, "I")
        case .bottomLeft: return ("왼쪽 아래", kVK_ANSI_J, "J")
        case .bottomRight: return ("오른쪽 아래", kVK_ANSI_K, "K")
        case .leftThird: return ("왼쪽 ⅓", kVK_ANSI_D, "D")
        case .centerThird: return ("가운데 ⅓", kVK_ANSI_F, "F")
        case .rightThird: return ("오른쪽 ⅓", kVK_ANSI_G, "G")
        case .leftTwoThirds: return ("왼쪽 ⅔", kVK_ANSI_E, "E")
        case .rightTwoThirds: return ("오른쪽 ⅔", kVK_ANSI_T, "T")
        case .maximize: return ("최대화", kVK_Return, "↩")
        case .center: return ("중앙 정렬", kVK_ANSI_C, "C")
        case .nextScreen: return ("다음 화면으로 이동", kVK_ANSI_N, "N")
        case .undo: return ("직전 창 배치 되돌리기", kVK_ANSI_Z, "Z")
        }
    }
}

struct TileMenu: View {
    @ObservedObject var desk: Desk

    var body: some View {
        Menu {
            ForEach(TileAction.allCases, id: \.self) { action in
                if [.topLeft, .leftThird, .maximize, .undo].contains(action) { Divider() }
                let item = action.shortcut
                let keys = desk.tileKeys.contains(action) ? "    ⌃⌥⌘" + item.symbol : ""
                Button(item.title + keys) { desk.tile(action) }
                    .disabled(action == .nextScreen && desk.screens.count < 2)
            }
        } label: {
            Label("창 분할", systemImage: "rectangle.split.2x1")
        }
        .fixedSize().controlSize(.regular)
        .disabled(!desk.trusted || desk.busy || desk.confirmation != nil)
    }
}

@MainActor
final class TileKeys {
    private static let signature: UInt32 = 0x5266726D // Rfrm
    private static weak var desk: Desk?
    private var handler: EventHandlerRef?
    private var bindings: [EventHotKeyRef] = []

    func start(_ desk: Desk) {
        guard handler == nil else { return }
        Self.desk = desk
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x5266726D, let action = TileAction(rawValue: key.id)
            else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { TileKeys.desk?.tile(action) }
            return noErr
        }, 1, &type, nil, &handler)
        guard status == noErr else {
            desk.feedback = "창 분할 단축키를 등록하지 못했어요."
            return
        }
        for action in TileAction.allCases {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            if RegisterEventHotKey(UInt32(action.shortcut.key), UInt32(controlKey | optionKey | cmdKey),
                                   id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                bindings.append(ref)
                desk.tileKeys.insert(action)
            } else {
                desk.feedback = "일부 단축키를 등록하지 못했어요. 창 분할 메뉴에서 실행해 주세요."
            }
        }
    }

    func stop() {
        for binding in bindings { UnregisterEventHotKey(binding) }
        bindings.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        Self.desk?.tileKeys.removeAll()
        Self.desk = nil
    }
}
