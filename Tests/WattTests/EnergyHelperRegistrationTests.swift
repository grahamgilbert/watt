import Foundation
import ServiceManagement
import XCTest
@testable import Watt

final class EnergyHelperRegistrationTests: XCTestCase {
    @MainActor func testAnExistingApprovedHelperRemainsRequestedIfRegistrationDisappears() {
        withRegistration {registration,service,defaults in
            service.status = .enabled
            registration.refresh()
            XCTAssertNil(registration.attention(connectionFailed:false))
            XCTAssertEqual(registration.attention(connectionFailed:true),.connection)

            service.status = .notRegistered
            let relaunched=EnergyHelperRegistration(service:service,defaults:defaults)
            relaunched.refresh()
            XCTAssertEqual(relaunched.attention(connectionFailed:false),.registration)
            XCTAssertEqual(service.registerCalls,0)
        }
    }

    @MainActor func testPendingApprovalDoesNotRegisterTwiceAndRevocationIsVisible() throws {
        try withRegistration {registration,service,_ in
            registration.refresh()
            XCTAssertNil(registration.attention(connectionFailed:false))
            try registration.install()
            XCTAssertEqual(registration.attention(connectionFailed:false),.approval)
            try registration.install()
            XCTAssertEqual(service.registerCalls,1)

            service.status = .enabled
            registration.refresh()
            XCTAssertNil(registration.attention(connectionFailed:false))
            service.status = .requiresApproval
            registration.refresh()
            XCTAssertEqual(registration.attention(connectionFailed:true),.approval)
        }
    }

    @MainActor func testInstallKeepsUserIntentAfterFailureAndAcceptsConcurrentRegistration() throws {
        try withRegistration {registration,service,_ in
            service.registrationResult = .notRegistered
            service.throwsOnRegistration=true
            XCTAssertThrowsError(try registration.install())
            XCTAssertEqual(registration.attention(connectionFailed:false),.registration)

            service.registrationResult = .requiresApproval
            try registration.install()
            XCTAssertEqual(registration.attention(connectionFailed:false),.approval)
        }
    }

    @MainActor func testRemovalClearsIntentAndReinstallSkipsUnregisteringAMissingService() throws {
        try withRegistration {registration,service,defaults in
            try registration.install(replacing:true)
            XCTAssertEqual(service.unregisterCalls,0)
            try registration.remove()
            XCTAssertEqual(service.unregisterCalls,1)
            XCTAssertNil(registration.attention(connectionFailed:true))

            let relaunched=EnergyHelperRegistration(service:service,defaults:defaults)
            relaunched.refresh()
            XCTAssertFalse(relaunched.isRequested)
            XCTAssertNil(relaunched.attention(connectionFailed:false))
        }
    }

    @MainActor private func withRegistration(
        _ test:(EnergyHelperRegistration,FakeEnergyHelperService,UserDefaults)throws->Void
    ) rethrows {
        let suite="watt-helper-registration-"+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        let service=FakeEnergyHelperService()
        try test(EnergyHelperRegistration(service:service,defaults:defaults),service,defaults)
    }
}

@MainActor private final class FakeEnergyHelperService: EnergyHelperService {
    var status:SMAppService.Status = .notRegistered
    var registrationResult:SMAppService.Status = .requiresApproval
    var throwsOnRegistration=false
    private(set) var registerCalls=0
    private(set) var unregisterCalls=0

    func register() throws {
        registerCalls+=1
        status=registrationResult
        if throwsOnRegistration {throw CocoaError(.fileWriteUnknown)}
    }

    func unregister() throws {
        unregisterCalls+=1
        status = .notRegistered
    }
}
