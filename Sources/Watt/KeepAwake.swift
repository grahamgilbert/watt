import Combine
import Foundation
import IOKit.pwr_mgt

@MainActor
final class KeepAwake: ObservableObject {
    enum Mode: String, CaseIterable {
        case off = "Off"
        case system = "Mac"
        case display = "Mac and Display"
    }

    @Published private(set) var mode: Mode = .off
    @Published private(set) var error: String?
    private var systemAssertion: IOPMAssertionID?
    private var displayAssertion: IOPMAssertionID?

    func setMode(_ newMode: Mode) {
        error = nil
        guard newMode != mode else { return }

        switch newMode {
        case .off:
            release(&displayAssertion)
            release(&systemAssertion)
        case .system:
            if systemAssertion == nil {
                guard let assertion = acquire(kIOPMAssertionTypePreventUserIdleSystemSleep) else { return }
                systemAssertion = assertion
            }
            release(&displayAssertion)
        case .display:
            guard let display = acquire(kIOPMAssertionTypePreventUserIdleDisplaySleep) else { return }
            if systemAssertion == nil {
                guard let system = acquire(kIOPMAssertionTypePreventUserIdleSystemSleep) else {
                    IOPMAssertionRelease(display)
                    return
                }
                systemAssertion = system
            }
            displayAssertion = display
        }

        mode = newMode
    }

    private func acquire(_ type: String) -> IOPMAssertionID? {
        var assertion: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Watt Keep Awake" as CFString, &assertion)
        guard result == kIOReturnSuccess else {
            error = "Couldn’t enable Keep Awake."
            return nil
        }
        return assertion
    }

    private func release(_ assertion: inout IOPMAssertionID?) {
        if let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
    }
}
