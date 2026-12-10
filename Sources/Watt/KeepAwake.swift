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
    private let createAssertion: (String, inout IOPMAssertionID) -> IOReturn
    private let releaseAssertion: (IOPMAssertionID) -> IOReturn
    private var systemAssertion: IOPMAssertionID?
    private var modeAssertion: IOPMAssertionID?

    init(
        createAssertion: @escaping (String, inout IOPMAssertionID) -> IOReturn = { type, id in
            IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Watt Keep Awake" as CFString, &id)
        },
        releaseAssertion: @escaping (IOPMAssertionID) -> IOReturn = IOPMAssertionRelease
    ) {
        self.createAssertion = createAssertion
        self.releaseAssertion = releaseAssertion
    }

    func setMode(_ newMode: Mode) {
        error = nil
        guard newMode != mode else { return }

        switch newMode {
        case .off:
            release(&modeAssertion)
            release(&systemAssertion)
        case .system:
            // Match caffeinate -is. The additional system assertion applies on AC power.
            guard replaceModeAssertion(with: kIOPMAssertionTypePreventSystemSleep) else { return }
        case .display:
            guard replaceModeAssertion(with: kIOPMAssertPreventUserIdleDisplaySleep) else { return }
        }

        mode = newMode
    }

    private func replaceModeAssertion(with type: String) -> Bool {
        guard let next = acquire(type) else { return false }
        if systemAssertion == nil {
            guard let system = acquire(kIOPMAssertPreventUserIdleSystemSleep) else {
                _ = releaseAssertion(next)
                return false
            }
            systemAssertion = system
        }
        release(&modeAssertion)
        modeAssertion = next
        return true
    }

    private func acquire(_ type: String) -> IOPMAssertionID? {
        var assertion: IOPMAssertionID = 0
        let result = createAssertion(type, &assertion)
        guard result == kIOReturnSuccess else {
            error = "Couldn’t enable Keep Awake."
            return nil
        }
        return assertion
    }

    private func release(_ assertion: inout IOPMAssertionID?) {
        if let id = assertion {
            _ = releaseAssertion(id)
            assertion = nil
        }
    }
}
