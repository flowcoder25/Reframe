import AppKit
import ServiceManagement

func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
    guard let event, event.eventID == kAEOpenApplication else { return false }
    return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
}

enum LoginCommand: String {
    case enable = "--enable-login"
    case status = "--login-status"

    func shouldRegister(_ state: SMAppService.Status) -> Bool {
        self == .enable && (state == .notRegistered || state == .notFound)
    }

    func run() -> Int32 {
        let service = SMAppService.mainApp
        if shouldRegister(service.status) {
            do { try service.register() }
            catch {
                let failure = error as NSError
                return fail("로그인 항목 등록 실패: \(failure.localizedDescription) (\(failure.domain) \(failure.code))")
            }
        }
        switch service.status {
        case .enabled:
            print("enabled")
        case .notRegistered:
            print("notRegistered")
            if self == .enable { return fail("로그인 항목에 등록되지 않았습니다.") }
        case .requiresApproval:
            print("requiresApproval")
            if self == .enable { return fail("시스템 설정의 로그인 항목에서 Reframe을 허용해 주세요.") }
        case .notFound:
            print("notFound")
            return fail("로그인 항목을 찾을 수 없습니다.")
        @unknown default:
            return fail("알 수 없는 로그인 항목 상태입니다.")
        }
        return EXIT_SUCCESS
    }

    private func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return EXIT_FAILURE
    }
}
