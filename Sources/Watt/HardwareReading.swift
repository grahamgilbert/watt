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

// Accessed only on the recorder's serial queue.
final class HardwareSensorCollector {
    #if arch(arm64)
    // A bounded set of die and core temperature keys observed across Apple Silicon generations.
    private static let cpuKeys = ["TCMz", "TCMb", "Tp00", "Tp01", "Tp04", "Tp05", "Tp09", "Tp0C", "Tp0D",
                                  "Tp0V", "Tp0Y", "Te04", "Te05", "Te09", "Te0H", "Te0S", "Tp1l", "Tp1p", "Tp1t"]
    private static let ignoresPlaceholder = true
    #else
    private static let cpuKeys = ["TCAD", "TC0D", "TC0E", "TC0F", "TC0C", "TC1C", "TC2C", "TC3C", "TC4C", "TCAC", "TCBC"]
    private static let ignoresPlaceholder = false
    #endif

    private var connection: UInt32 = 0
    private var availableCPUKeys: [String]?
    private var retryAt: TimeInterval = 0

    deinit { watt_smc_close(connection) }

    func reset() {
        watt_smc_close(connection)
        connection = 0
        availableCPUKeys = nil
        retryAt = 0
    }

    func sample() -> HardwareReading {
        let process = ProcessInfo.processInfo
        let pressure = HardwareReading.ThermalPressure(process.thermalState)
        if connection == 0, process.systemUptime >= retryAt {
            connection = watt_smc_open()
            retryAt = process.systemUptime + 60
        }
        guard connection != 0 else { return HardwareReading(thermalPressure: pressure) }

        let temperatures = (availableCPUKeys ?? Self.cpuKeys).compactMap { key in
            numericValue(key).map { (key: key, value: $0) }
        }
        if availableCPUKeys == nil, !temperatures.isEmpty { availableCPUKeys = temperatures.map(\.key) }
        return HardwareReading(fanRPM: Self.readFans(numericValue),
                               cpuCelsius: Self.hottestCPU(temperatures.map(\.value), ignoresPlaceholder: Self.ignoresPlaceholder),
                               thermalPressure: pressure)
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

    static func hottestCPU(_ temperatures: [Double], ignoresPlaceholder: Bool) -> Double? {
        // Some Apple Silicon sensors report a fixed 40 °C when their reading is unavailable.
        temperatures.filter { (1...125).contains($0) && (!ignoresPlaceholder || $0 != 40) }.max()
    }
}
