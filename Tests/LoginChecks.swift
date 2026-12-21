import AppKit
import ServiceManagement

@main
struct LoginChecks {
    static func main() {
        func event(_ id: AEEventID) -> NSAppleEventDescriptor {
            NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: id, targetDescriptor: nil,
                                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        }

        precondition(!isLoginLaunch(nil))
        let open = event(kAEOpenApplication)
        precondition(!isLoginLaunch(open))
        open.setParam(NSAppleEventDescriptor(enumCode: kAEOpenDocuments), forKeyword: keyAEPropData)
        precondition(!isLoginLaunch(open))
        let login = NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem)
        open.setParam(login, forKeyword: keyAEPropData)
        precondition(isLoginLaunch(open))
        let reopen = event(kAEReopenApplication)
        reopen.setParam(login, forKeyword: keyAEPropData)
        precondition(!isLoginLaunch(reopen))

        for state: SMAppService.Status in [.notRegistered, .enabled, .requiresApproval, .notFound] {
            precondition(!LoginCommand.status.shouldRegister(state))
        }
        precondition(LoginCommand.enable.shouldRegister(.notRegistered))
        precondition(LoginCommand.enable.shouldRegister(.notFound))
        precondition(!LoginCommand.enable.shouldRegister(.enabled))
        precondition(!LoginCommand.enable.shouldRegister(.requiresApproval))
        print("Login checks passed")
    }
}
