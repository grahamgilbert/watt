import CTelemetry
import Foundation

struct HardwareReading: Codable {
    enum ThermalPressure: String, Codable {
        case nominal, fair, serious, critical

        init?(_ state: ProcessInfo.ThermalState) {
            switch state {
            case .nominal: self = .nominal
            case .fair: self = .fair
            case .serious: self = .serious
            case .critical: self = .critical
            @unknown default: return nil
            }
        }

        var label: String { rawValue.capitalized }
    }

    // A missing count differs from a known fanless Mac. Individual fan slots can be unreadable.
    var fanRPM: [Double?]?
    var cpuCelsius: Double?
    var thermalPressure: ThermalPressure?
    var temperatures: [String: Double]?

    var fastestFanRPM: Double? { fanRPM?.compactMap { $0 }.max() }

    var fanCaption: String {
        guard let fanRPM else { return "Sensor unavailable" }
        guard !fanRPM.isEmpty else { return "No fans detected" }
        let reported = fanRPM.compactMap { $0 }.count
        if reported == 0 { return "Sensor unavailable" }
        if reported < fanRPM.count { return "\(reported) of \(fanRPM.count) fans reporting" }
        return reported == 1 ? "Actual speed" : "Fastest of \(reported) fans"
    }
}

struct TemperatureSensor: Identifiable {
    let id: String
    let celsius: Double?

    static let hidPrefix = "HID:"

    var name: String {
        guard id.hasPrefix(Self.hidPrefix) else { return id }
        return id.dropFirst(Self.hidPrefix.count).components(separatedBy: " · ").first ?? id
    }

    var deviceIdentifier: String? {
        guard id.hasPrefix(Self.hidPrefix) else { return nil }
        return id.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
    }

    var group: String {
        // Group labels are best-effort descriptions of the device's names. They
        // don't determine which sensors are discovered or shown.
        #if arch(arm64)
        if id.hasPrefix("Tp") || id.hasPrefix("Te") { return "CPU" }
        #endif
        switch id {
        case _ where id.hasPrefix("TCG"), _ where id.hasPrefix("TG"), _ where id.hasPrefix("Tg"),
             _ where id.hasPrefix("HID:GPU"): return "GPU"
        case _ where id.hasPrefix("TC"), _ where id.hasPrefix("HID:pACC"), _ where id.hasPrefix("HID:eACC"): return "CPU"
        case _ where id.hasPrefix("TH"): return "Storage"
        case _ where id.hasPrefix("TW"): return "Wi-Fi"
        case _ where id.hasPrefix("TB"): return "Battery"
        case _ where id.hasPrefix(Self.hidPrefix): return "PMU"
        default: return "Other SMC"
        }
    }
}

// Accessed only on the recorder's serial queue.
final class HardwareSensorCollector {
    private var connection: UInt32 = 0
    private var smcSensors: [(id: String, key: WattSMCKey)]?
    private var hidReader: OpaquePointer?
    private var retryAt: TimeInterval = 0

    deinit {
        watt_smc_close(connection)
        watt_hid_close_temperatures(hidReader)
    }

    func reset() {
        watt_smc_close(connection)
        connection = 0
        smcSensors = nil
        watt_hid_close_temperatures(hidReader)
        hidReader = nil
        retryAt = 0
    }

    func sample() -> HardwareReading {
        let process = ProcessInfo.processInfo
        let pressure = HardwareReading.ThermalPressure(process.thermalState)
        if process.systemUptime >= retryAt {
            if connection == 0 { connection = watt_smc_open() }
            if smcSensors == nil, connection != 0 { discoverSMCSensors() }
            if hidReader == nil { hidReader = watt_hid_open_temperatures() }
            retryAt = process.systemUptime + 60
        }

        var temperatures: [String: Double] = [:]
        var hottestCPU: Double?
        func record(_ id: String, _ value: Double) {
            let celsius = (value * 100).rounded() / 100
            temperatures[id] = celsius
            if TemperatureSensor(id: id, celsius: celsius).group == "CPU" {
                hottestCPU = max(hottestCPU ?? celsius, celsius)
            }
        }
        for sensor in smcSensors ?? [] {
            var value = 0.0
            if watt_smc_read_key_numeric(connection, sensor.key, &value) != 0,
               Self.usableSMCTemperature(value, type: sensor.key.type) {
                record(sensor.id, value)
            }
        }
        if let hidReader, let readings = watt_hid_copy_temperatures(hidReader) as? [String: Double] {
            for (name, value) in readings { record(TemperatureSensor.hidPrefix + name, value) }
        }
        return HardwareReading(fanRPM: Self.readFans(numericValue),
                               cpuCelsius: hottestCPU, thermalPressure: pressure,
                               temperatures: temperatures.isEmpty ? nil : temperatures)
    }

    private func discoverSMCSensors() {
        let count = watt_smc_key_count(connection)
        // A bad key count must never turn discovery into an unbounded driver loop.
        guard (1...16_384).contains(count) else { return }
        var seen = Set<String>()
        smcSensors = (0..<count).compactMap { index in
            var key = WattSMCKey()
            guard watt_smc_temperature_key_at(connection, index, &key) != 0 else { return nil }
            let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: key.code >> $0) }
            guard bytes.allSatisfy({ (32...126).contains($0) }) else { return nil }
            let id = String(decoding: bytes, as: UTF8.self)
            return seen.insert(id).inserted ? (id, key) : nil
        }
    }

    private func numericValue(_ key: String) -> Double? {
        var value = 0.0
        return watt_smc_read_numeric(connection, key, &value) != 0 ? value : nil
    }

    static func readFans(_ read: (String) -> Double?) -> [Double?]? {
        guard let count = read("FNum"), (0...16).contains(count), count.rounded() == count else { return nil }
        return (0..<Int(count)).map { index in
            let slot = String(index, radix: 16, uppercase: true)
            guard let value = read("F\(slot)Ac"), (0...50_000).contains(value) else { return nil }
            return value
        }
    }

    static func usableSMCTemperature(_ celsius: Double, type: UInt32) -> Bool {
        // Some Apple Silicon sensors report a fixed 40 °C when their reading is unavailable.
        guard celsius > 0, celsius <= 125 else { return false }
        return type != 0x666C7420 || celsius != 40 // 'flt '
    }
}
