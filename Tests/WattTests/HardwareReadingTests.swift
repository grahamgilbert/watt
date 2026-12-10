import CTelemetry
import XCTest
@testable import Watt

final class HardwareReadingTests: XCTestCase {
    func testSMCDecodesAppleSiliconFloatsAndIntelFixedPoint() {
        XCTAssertEqual(decode("ui8 ", [2]), 2)
        XCTAssertEqual(decode("ui32", [0, 0, 6, 0xC0]), 1_728)
        XCTAssertEqual(decode("flt ", [0, 0, 0x7A, 0x44]), 1_000)
        XCTAssertEqual(decode("fpe2", [0x0F, 0xA0]), 1_000)
        XCTAssertEqual(decode("sp78", [0x20, 0x80]), 32.5)
        XCTAssertEqual(decode("sp78", [0xFF, 0x80]), -0.5)
        XCTAssertNil(decode("flt ", [0, 0, 0x80, 0x7F]))
        XCTAssertNil(decode("fpe2", [0x0F]))
        XCTAssertNil(decode("flag", [1]))
    }

    func testFanlessStoppedAndMissingFansRemainDistinct() {
        XCTAssertNil(HardwareSensorCollector.readFans { _ in nil })
        XCTAssertEqual(HardwareSensorCollector.readFans { _ in 0 }, [])
        let readings: [String: Double] = ["FNum": 3, "F0Ac": 0, "F2Ac": 2_100]
        let fans = HardwareSensorCollector.readFans { readings[$0] }
        XCTAssertEqual(fans, [0, nil, 2_100])
        XCTAssertEqual(HardwareReading(fanRPM: fans).fastestFanRPM, 2_100)
        XCTAssertEqual(HardwareReading(fanRPM: [0]).fastestFanRPM, 0)
        XCTAssertNil(HardwareReading(fanRPM: [nil]).fastestFanRPM)
    }

    func testTemperatureRejectsInactiveAndInvalidReadings() {
        XCTAssertTrue(HardwareSensorCollector.usableSMCTemperature(33.8, type: code("flt ")))
        for invalid in [40, -4, 0, 160, .nan] {
            XCTAssertFalse(HardwareSensorCollector.usableSMCTemperature(invalid, type: code("flt ")))
        }
        XCTAssertTrue(HardwareSensorCollector.usableSMCTemperature(40, type: code("sp78")))
    }

    func testTemperatureDiscoveryClassifiesUnknownKeysByEncoding() {
        XCTAssertEqual(watt_smc_is_temperature_key(.init(code: code("TX7!"), type: code("flt "), size: 4)), 1)
        XCTAssertEqual(watt_smc_is_temperature_key(.init(code: code("TS0X"), type: code("sp78"), size: 2)), 1)
        XCTAssertEqual(watt_smc_is_temperature_key(.init(code: code("PX7!"), type: code("flt "), size: 4)), 0)
        XCTAssertEqual(watt_smc_is_temperature_key(.init(code: code("Ta01"), type: code("flt "), size: 4)), 0)
        XCTAssertEqual(watt_smc_is_temperature_key(.init(code: code("TX7!"), type: code("ui32"), size: 4)), 0)
    }

    func testSensorHistoryPreservesMissingSamplesAndIndividualFanValues() throws {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let old = Frame(time: time, cpu: 0, memory: 0, compressed: 0, swap: 0,
                        download: 0, upload: 0, processes: [], denied: 0)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        XCTAssertNil(try decoder.decode(Frame.self, from: encoder.encode(old)).hardware)

        var current = old
        current.time = time.addingTimeInterval(5)
        current.hardware = HardwareReading(fanRPM: [0, nil, 1_900], cpuCelsius: 48.5, thermalPressure: .fair,
                                           temperatures: ["TgX1": 32.5, "HID:PMU tdev5 · abc": 28])
        current = try decoder.decode(Frame.self, from: encoder.encode(current))
        let frames = [old, current]
        let fans = detail(.fanSpeed, current: current, frames: frames)
        XCTAssertEqual(fans.points.map(\.value), [1_900])
        XCTAssertEqual(fans.facts.map(\.value), ["0 RPM", "Unavailable", "1900 RPM"])
        XCTAssertTrue(fans.rows.isEmpty)
        XCTAssertTrue(fans.emptyTitle.isEmpty)

        let thermals = detail(.thermals, current: current, frames: frames)
        XCTAssertEqual(thermals.points.map(\.value), [48.5])
        XCTAssertEqual(thermals.readouts.map(\.value), ["48.5", "Fair"])
        XCTAssertTrue(thermals.emptyTitle.isEmpty)

        let gpu = detail(.thermals, current: current, frames: frames, mode: "TgX1", selectedTime: old.time)
        XCTAssertEqual(gpu.temperatureSensors.map(\.name), ["TgX1", "PMU tdev5"])
        XCTAssertEqual(gpu.temperatureSensors.map(\.celsius), [nil, nil])
        XCTAssertEqual(gpu.points.map(\.value), [32.5])
        XCTAssertEqual(gpu.readouts.first?.value, "—")
        XCTAssertEqual(gpu.chartTitle, "GPU · TgX1")
    }

    private func code(_ type: String) -> UInt32 {
        type.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private func decode(_ type: String, _ bytes: [UInt8]) -> Double? {
        var value = 0.0
        return watt_smc_decode_numeric(code(type), bytes, UInt32(bytes.count), &value) != 0 ? value : nil
    }

    private func detail(_ item: PopupItemID, current: Frame, frames: [Frame], mode: String = "CPU",
                        selectedTime: Date? = nil) -> PopupDetailData {
        PopupDetailData.make(frame: current, frames: frames, gaps: [], item: item, selectedTime: selectedTime,
                             duration: 60, mode: mode, scope: "", selectedRowID: nil, physicalMemory: 0)
    }
}
