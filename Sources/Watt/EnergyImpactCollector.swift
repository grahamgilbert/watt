import Foundation
import Combine
import ServiceManagement
import WattEnergyProtocol

// Registration happens after an explicit user action. The collector reconnects only to an approved helper.
@MainActor final class EnergyImpactCollector:ObservableObject {
    @Published private(set) var status="Apple Energy Impact collector is not installed."
    @Published private(set) var isInstalled=false
    @Published private(set) var needsApproval=false
    @Published private(set) var isRunning=false
    @Published private(set) var lastSampleDate:Date?
    @Published private(set) var lastError:String?
    @Published private(set) var isSignedBuild=false
    @Published private(set) var processMetricsError:String?
    @Published private(set) var attention:EnergyHelperAttention?
    private let registration=EnergyHelperRegistration(service:SystemEnergyHelperService(),defaults:.standard)
    // The running executable's identity cannot change. Rechecking it on every activation
    // needlessly walks the code signature on the main thread.
    private let team=EnergyServiceIdentity.currentTeam(identifier:EnergyServiceConfiguration.appIdentifier)
    private let hasBundledHelper:Bool = {
        let library=Bundle.main.bundleURL.appendingPathComponent("Contents/Library")
        let plist=library.appendingPathComponent("LaunchDaemons/"+EnergyServiceConfiguration.plistName)
        let executable=library.appendingPathComponent("HelperTools/WattEnergyHelper")
        return FileManager.default.fileExists(atPath:plist.path) && FileManager.default.isExecutableFile(atPath:executable.path)
    }()
    private var timer:Timer?
    private var captureTimeout:Timer?
    private let decodingQueue=DispatchQueue(label:"com.grahamgilbert.Watt.Energy.decode",qos:.utility)
    private var connection:NSXPCConnection?
    private var connectionID=UUID()
    private var activeCapture:UUID?
    private var requestedInterval:TimeInterval=5
    private var registrationCheckAfter:TimeInterval=0
    private var reconnectAfter:TimeInterval=0
    init() {refreshStatus()}
    func refreshStatus() {
        if isSignedBuild != (team != nil) {isSignedBuild=team != nil}
        guard isSignedBuild else {status="Apple Energy Impact requires a Developer ID-signed Watt release.";return}
        registration.refresh()
        registrationCheckAfter=ProcessInfo.processInfo.systemUptime+5
        let value=registration.status
        let wasInstalled=isInstalled
        let enabled=value == .enabled && registration.isRequested && hasBundledHelper
        if isInstalled != enabled {isInstalled=enabled}
        let approvalNeeded=value == .requiresApproval && registration.isRequested && hasBundledHelper
        if needsApproval != approvalNeeded {needsApproval=approvalNeeded}
        if wasInstalled && !isInstalled {
            disconnect()
            PrivilegedProcessClient.shared.stop()
            lastSampleDate=nil
            lastError=nil
            reconnectAfter=0
        }
        let message:String?
        switch value {
        case _ where !hasBundledHelper:message="The energy helper is missing from this app bundle."
        case .enabled:message = !isRunning && lastError == nil ? (timer == nil ? "Apple Energy Impact collection is stopped." : "Checking the Watt helper…") : nil
        case .requiresApproval:message="Approve the Watt energy collector in Login Items & Extensions."
        case .notRegistered:message="Apple Energy Impact collector is not installed."
        case .notFound:message="macOS couldn’t find the Watt helper registration."
        @unknown default:message="Apple Energy Impact collector status is unavailable."
        }
        if let message,status != message {status=message}
        updateAttention()
    }
    func install() {registerHelper(replacing:false)}
    func reinstall() {registerHelper(replacing:true)}
    private func registerHelper(replacing:Bool) {
        guard isSignedBuild else {return}
        guard hasBundledHelper else {
            registration.request()
            refreshStatus()
            return
        }
        if replacing {stop()}
        do {
            try registration.install(replacing:replacing)
            reconnectNow()
        } catch {
            start(interval:requestedInterval)
            lastError=error.localizedDescription;status=error.localizedDescription
            updateAttention()
        }
    }
    func requestApproval() {SMAppService.openSystemSettingsLoginItems()}
    func reconnectNow() {
        stop()
        start(interval:requestedInterval)
    }
    func unregister() {
        guard isSignedBuild else {return}
        stop()
        do {try registration.remove();refreshStatus()}
        catch {
            start(interval:requestedInterval)
            lastError=error.localizedDescription;status=error.localizedDescription
            updateAttention()
        }
    }
    func start(interval:TimeInterval=5) {
        guard isSignedBuild,interval.isFinite else {return}
        let cadence=min(60,max(2,interval))
        let timerChanged=timer == nil || cadence != requestedInterval
        if timerChanged {
            requestedInterval=cadence
            timer?.invalidate()
            let timer=Timer(timeInterval:cadence,repeats:true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            timer.tolerance=min(1,cadence*0.1)
            self.timer=timer;RunLoop.main.add(timer,forMode:.common)
        }
        refreshStatus()
        if timerChanged || !isRunning {tick()}
    }
    private func tick() {
        guard timer != nil else {return}
        let uptime=ProcessInfo.processInfo.systemUptime
        if uptime>=registrationCheckAfter {refreshStatus()}
        updateAttention()
        guard isInstalled,let team,uptime>=reconnectAfter else {return}
        if connection == nil {
            PrivilegedProcessClient.shared.start(team:team)
            let value=NSXPCConnection(machServiceName:EnergyServiceConfiguration.serviceName,options:.privileged)
            value.remoteObjectInterface=NSXPCInterface(with:WattEnergyServiceProtocol.self)
            value.setCodeSigningRequirement(EnergyServiceIdentity.requirementString(identifier:EnergyServiceConfiguration.helperIdentifier,team:team))
            let id=UUID();connectionID=id
            value.invalidationHandler={ [weak self] in Task { @MainActor in self?.connectionEnded(id) } }
            value.interruptionHandler={ [weak self] in Task { @MainActor in self?.connectionEnded(id) } }
            connection=value;value.resume()
            isRunning=true
        }
        capture()
    }
    func stop() {
        guard isSignedBuild else {return}
        PrivilegedProcessClient.shared.stop()
        timer?.invalidate();timer=nil
        disconnect()
        reconnectAfter=0;lastError=nil;lastSampleDate=nil
        status="Apple Energy Impact collection is stopped."
        updateAttention()
    }
    private func disconnect() {
        captureTimeout?.invalidate();captureTimeout=nil
        isRunning=false;activeCapture=nil;connectionID=UUID()
        let old=connection;connection=nil;old?.invalidate()
        EnergyImpactCache.shared.clear()
    }
    private func connectionEnded(_ id:UUID,message:String="Watt couldn’t reach its helper. It will retry automatically.") {
        guard connectionID==id else {return}
        disconnect()
        reconnectAfter=ProcessInfo.processInfo.systemUptime+15
        lastError=message;status=message
        updateAttention()
    }
    private func updateAttention() {
        let processError=PrivilegedProcessClient.shared.lastError
        if processMetricsError != processError {processMetricsError=processError}
        let next:EnergyHelperAttention? = registration.isRequested && !hasBundledHelper ? .missing :
            registration.attention(connectionFailed:lastError != nil || processError != nil)
        if attention != next {attention=next}
    }
    private func capture() {
        guard isRunning,activeCapture == nil,let connection else {return}
        let token=UUID();activeCapture=token
        let id=connectionID
        guard let proxy=connection.remoteObjectProxyWithErrorHandler({ [weak self] _ in
            Task { @MainActor in
                guard let self,self.activeCapture==token else {return}
                self.connectionEnded(id)
            }
        }) as? WattEnergyServiceProtocol else {
            connectionEnded(id);return
        }
        proxy.capture { [weak self] data,error in
            Task { @MainActor in self?.received(data,error:error,token:token) }
        }
        let timeout=Timer(timeInterval:11,repeats:false) { [weak self] _ in
            Task { @MainActor in
                guard let self,self.activeCapture==token else {return}
                self.connectionEnded(id,message:"The Watt helper didn’t respond. Watt will retry automatically.")
            }
        }
        captureTimeout=timeout;RunLoop.main.add(timeout,forMode:.common)
    }
    private func received(_ data:Data?,error:String?,token:UUID) {
        guard isRunning,activeCapture==token else {return}
        captureTimeout?.invalidate();captureTimeout=nil
        guard let data,error == nil,data.count<=EnergyServiceConfiguration.maximumOutputBytes else {
            activeCapture=nil
            lastError=error ?? "Energy collector returned no sample.";status=lastError!;EnergyImpactCache.shared.clear();updateAttention();return
        }
        decodingQueue.async { [weak self] in
            let sample:EnergyImpactSample?,failure:String?
            do {
                let value=try JSONDecoder().decode(EnergyImpactSample.self,from:data)
                try value.validate()
                guard value.endedAt<=Date(),Date().timeIntervalSince(value.endedAt)<=15 else {throw EnergyImpactParseError.invalidSample}
                sample=value;failure=nil
            } catch {sample=nil;failure=error.localizedDescription}
            Task { @MainActor in self?.decoded(sample,error:failure,token:token) }
        }
    }
    private func decoded(_ sample:EnergyImpactSample?,error:String?,token:UUID) {
        // A stop, sleep, or replaced connection while decoding must not revive old data.
        guard isRunning,activeCapture==token else {return}
        activeCapture=nil
        guard let sample else {
            lastError=error ?? "Energy collector returned no sample.";status=lastError!;EnergyImpactCache.shared.clear();updateAttention();return
        }
        EnergyImpactCache.shared.store(sample);lastSampleDate=sample.endedAt;lastError=nil
        status=sample.hasEnergyValues ? "Collecting Apple’s process Energy Impact estimates." : "Apple Energy Impact was unavailable in this sample."
        updateAttention()
    }
}
