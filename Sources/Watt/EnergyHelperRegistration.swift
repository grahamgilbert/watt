import Foundation
import ServiceManagement
import WattEnergyProtocol

@MainActor protocol EnergyHelperService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

@MainActor struct SystemEnergyHelperService: EnergyHelperService {
    private let service = SMAppService.daemon(plistName: EnergyServiceConfiguration.plistName)

    var status: SMAppService.Status { service.status }
    func register() throws { try service.register() }
    func unregister() throws { try service.unregister() }
}

enum EnergyHelperAttention: Equatable {
    case approval, registration, connection, missing

    var title: String {
        switch self {
        case .approval: return "Watt helper needs approval"
        case .registration: return "Watt helper needs registration"
        case .connection: return "Watt helper is unavailable"
        case .missing: return "Watt helper is missing"
        }
    }
}

@MainActor final class EnergyHelperRegistration {
    static let preferenceKey = "energy.helper.requested"
    private let service: any EnergyHelperService
    private let defaults: UserDefaults
    private(set) var status: SMAppService.Status = .notRegistered

    init(service: any EnergyHelperService, defaults: UserDefaults) {
        self.service = service
        self.defaults = defaults
    }

    var isRequested: Bool { defaults.bool(forKey: Self.preferenceKey) }
    var isRegistered: Bool { status == .enabled || status == .requiresApproval }

    func request() { defaults.set(true, forKey: Self.preferenceKey) }

    func refresh() {
        status = service.status
        // Adopt an existing helper on upgrade. An explicit removal stays an opt-out.
        if isRegistered, defaults.object(forKey: Self.preferenceKey) == nil {
            defaults.set(true, forKey: Self.preferenceKey)
        }
    }

    func install(replacing: Bool = false) throws {
        request()
        refresh()
        if replacing && isRegistered { try unregister() }
        else if isRegistered { return }
        do {
            try service.register()
            refresh()
        } catch {
            refresh()
            // An approval change or concurrent registration can complete the request.
            if !isRegistered { throw error }
        }
    }

    func remove() throws {
        refresh()
        if isRegistered { try unregister() }
        defaults.set(false, forKey: Self.preferenceKey)
    }

    func attention(connectionFailed: Bool) -> EnergyHelperAttention? {
        guard isRequested else { return nil }
        switch status {
        case .requiresApproval: return .approval
        case .notRegistered: return .registration
        case .notFound: return .missing
        case .enabled: return connectionFailed ? .connection : nil
        @unknown default: return .connection
        }
    }

    private func unregister() throws {
        do {
            try service.unregister()
            refresh()
        } catch {
            refresh()
            if isRegistered { throw error }
        }
    }
}
