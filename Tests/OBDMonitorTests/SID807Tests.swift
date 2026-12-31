import Foundation
import XCTest
@testable import OBDMonitor

final class SID807Tests: XCTestCase {
    // Synthetic ELM responses. Byte positions exclude the service and local ID.
    private let cooling = "21CD\r011\r0: 61 CD 03 20 00 84\r1: 00 00 00 00 00 00 39\r2: 01 2D 02 00\r>"

    private func frame(_ id: String, _ length: Int, _ bytes: [Int: UInt8]) -> String {
        "61" + id + (1...length).map { String(format: "%02X", bytes[$0] ?? 0) }.joined() + "\r>"
    }

    private func fields(_ query: Query, _ raw: String) throws -> [String: Signal] {
        let values = try XCTUnwrap(query.decode(raw).signals)
        return Dictionary(uniqueKeysWithValues: values.map { ($0.name, $0) })
    }

    func testChargingAndPedalsDistinguishSwitchFromFunctionAndVoltage() throws {
        let c7 = try fields(.charging, frame("C7", 56, [12: 43, 16: 5, 17: 190, 18: 86, 26: 16, 29: 6]))
        XCTAssertEqual(c7["battery_temperature"]?.value, -7)
        XCTAssertEqual(try XCTUnwrap(c7["battery_charge_voltage_setting"]).value, 14.7, accuracy: 0.001)
        XCTAssertEqual(c7["ancillaries_battery_charge_status"]?.value, 86)
        XCTAssertEqual(c7["stop_and_start_switch"]?.value, 1)
        XCTAssertEqual(c7["status_stop_and_start_function"]?.value, 6)
        XCTAssertNotNil(c7["status_stop_and_start_function"]?.label)
        let cc = try fields(.electrical, frame("CC", 29, [4: 2, 9: 18, 10: 0x83, 16: 125]))
        XCTAssertEqual(cc["battery_voltage"]?.value, 12.5)
        XCTAssertEqual(cc["principal_brake_pedal"]?.value, 1)
        XCTAssertEqual(cc["clutch_pedal"]?.value, 0)
        XCTAssertEqual(cc["accelerator_pedal_position"]?.value, 18)
        XCTAssertEqual(cc["gear_ratio"]?.value, 3)
        XCTAssertEqual(cc["type_of_gearbox"]?.value, 2)
    }

    func testInjectionAndAirTargetsAreNotFeedback() throws {
        let c9 = try fields(.injection, frame("C9", 40, [11: 1, 12: 44, 13: 1, 14: 34,
                                                        18: 1, 20: 2, 22: 3, 24: 4, 39: 4, 40: 226]))
        XCTAssertEqual(c9["fuel_pressure_reference_value"]?.value, 300)
        XCTAssertEqual(c9["measured_fuel_pressure"]?.value, 290)
        for cylinder in 1...4 {
            let factor = try XCTUnwrap(c9["cylinder_\(cylinder)_injector_flow_correction_factor"])
            XCTAssertEqual(factor.value, Double(cylinder) * 0.00003052, accuracy: 1e-10)
            XCTAssertNil(factor.unit)
        }
        XCTAssertEqual(c9["cylinder_4_injection_time"]?.value, 1)
        let ca = try fields(.air, frame("CA", 41, [7: 5, 8: 220, 9: 5, 10: 120, 21: 37, 22: 32, 23: 3, 24: 132]))
        XCTAssertEqual(ca["turbocharger_pressure_reference_value"]?.value, 1500)
        XCTAssertEqual(ca["turbo_pressure_measured"]?.value, 1400)
        XCTAssertEqual(ca["egr_valve_position_instructions"]?.value, 37)
        XCTAssertEqual(ca["egr_valve_position_copy"]?.value, 32)
        XCTAssertEqual(ca["opening_cyclic_ratio_egr_valve_control"]?.value, -10)
    }

    func testFilterCountersFlagsAndAdditive() throws {
        let cb = try fields(.filter, frame("CB", 37, [10: 15, 11: 160, 12: 17, 13: 1, 14: 2, 15: 3,
                                                     17: 6, 18: 8, 20: 1, 21: 44, 28: 0x14, 30: 123, 31: 2, 32: 1]))
        XCTAssertEqual(cb["total_weight_soot_particle_filter"]?.value, 4)
        XCTAssertEqual(cb["ash_level_particle_filter"]?.value, 17)
        XCTAssertEqual(cb["distance_remaining_before_replacement_particle"]?.value, 66051)
        XCTAssertEqual(cb["difference_pressure_between_particulate_emission"]?.value, 6)
        XCTAssertEqual(cb["volume_additive_tank"]?.value, 2048)
        XCTAssertEqual(cb["amount_additive_additive_tank"]?.value, 300)
        XCTAssertEqual(cb["minimum_additive_level"]?.value, 0)
        XCTAssertEqual(cb["status_regeneration"]?.value, 1)
        XCTAssertEqual(cb["authorisation_of_regeneration"]?.value, 1)
        XCTAssertEqual(cb["distance_travelled_since_last_regeneration"]?.value, 123)
        XCTAssertEqual(cb["average_distance_between_last_10_regenerations"]?.value, 513)
    }

    func testCoolingMultiframeAndUnknownOilStatus() throws {
        let cd = try fields(.cooling, cooling)
        XCTAssertEqual(cd["engine_speed"]?.value, 800)
        XCTAssertEqual(cd["coolant_temperature"]?.value, 82)
        XCTAssertEqual(cd["oil_temperature"]?.value, -5)
        XCTAssertEqual(cd["air_conditioning_circuit_pressure"]?.number, "5.7")
        XCTAssertEqual(cd["air_conditioning_circuit_pressure"]?.unit, "bar")
        let unknown = try fields(.cooling, frame("CD", 15, [12: 255]))
        XCTAssertEqual(unknown["oil_pressure"]?.value, 255)
        XCTAssertNil(unknown["oil_pressure"]?.label)
    }

    func testLastFramePaddingDoesNotChangeOilLevel() throws {
        for padding in [" FF FF FF", " 00 00 00"] {
            let raw = cooling.replacingOccurrences(of: "02 00\r>", with: "02 00" + padding + "\r>")
            XCTAssertEqual(try fields(.cooling, raw)["oil_level"]?.value, 512)
        }
        let mixed = cooling.replacingOccurrences(of: "02 00\r>", with: "02 00 00 FF 00\r>")
        XCTAssertThrowsError(try Query.cooling.decode(mixed))
    }

    func testRejectsWrongServiceIdentifierLengthAndFragmentOrder() {
        for bad in ["NO DATA\r>", "7F 21 31\r>", frame("CB", 15, [:]), frame("CD", 14, [:]), frame("CD", 16, [:]),
                    cooling.replacingOccurrences(of: "61 CD", with: "62 CD"),
                    cooling.replacingOccurrences(of: "1:", with: "2:"),
                    cooling.replacingOccurrences(of: "011", with: "010"),
                    cooling.replacingOccurrences(of: "84\r1:", with: "\r1: 84"), String(cooling.dropLast())] {
            XCTAssertThrowsError(try Query.cooling.decode(bad))
        }
    }

    private var replies: [String: String] {
        ["ATI": "ELM327 v2.1>", "ATRV": "12.6V>", "0100": "410080180001>",
         "ATDP": "ISO 15765-4 (CAN 11/500)>", "010D": "410D00>", "ATD": "OK>",
         "ATSH6A8": "OK>", "ATCRA688": "OK>", "ATFCSH6A8": "OK>", "ATFCSD300000": "OK>", "ATFCSM1": "OK>",
         "21C7": frame("C7", 56, [:]), "21C9": frame("C9", 40, [:]), "21CA": frame("CA", 41, [:]),
         "21CB": "NO DATA\r>", "21CC": frame("CC", 29, [:]), "21CD": cooling]
    }

    func testUnconfirmedMovingOrUnroutableNeverRequestsPSAData() throws {
        XCTAssertNil(Mode(["psa"]))
        XCTAssertNil(Mode(["psa", "21CB"]))
        let mode = try XCTUnwrap(Mode(["psa", "--confirm-sid807-br2"]))
        for (command, bad) in [("010D", "410D01>"), ("010D", "NO DATA>"), ("ATDP", "CAN>"), ("ATFCSM1", "?>")] {
            var session = Session()
            var sent = [String]()
            var frames = replies
            frames[command] = bad
            XCTAssertThrowsError(try session.run(mode) { q in
                sent.append(q.rawValue)
                return try XCTUnwrap(frames[q.rawValue])
            })
            XCTAssertFalse(sent.contains { $0.hasPrefix("21") })
            if command == "ATFCSM1" { XCTAssertEqual(sent.last, "ATD") }
        }
    }

    func testPartialSnapshotExportsMeasurementsWithoutInventingFilterData() throws {
        var session = Session()
        let frames = replies
        try session.run(.sid807) { try XCTUnwrap(frames[$0.rawValue]) }
        let commands = session.readings.map(\.command)
        XCTAssertEqual(commands.suffix(7), ["21C7", "21C9", "21CA", "21CB", "21CC", "21CD", "ATD"])
        let directory = try session.export(in: FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = try Data(contentsOf: directory.appendingPathComponent("releves.json"))
        let rows = try JSONDecoder().decode([Reading].self, from: data)
        let failed = try XCTUnwrap(rows.first { $0.command == "21CB" })
        XCTAssertNil(failed.signals)
        XCTAssertEqual(failed.error, "21CB : NO DATA")
        let cd = try XCTUnwrap(rows.first { $0.command == "21CD" })
        XCTAssertEqual(cd.raw, cooling)
        XCTAssertEqual(cd.signals?.first { $0.name == "oil_temperature" }?.value, -5)
        let csv = try String(contentsOf: directory.appendingPathComponent("releves.csv"), encoding: .utf8)
        XCTAssertTrue(csv.contains("\"21CD\",-5,,\"oil_temperature\",\"°C\""))
        XCTAssertTrue(csv.contains("21CB : NO DATA"))
        XCTAssertFalse(csv.contains("total_weight_soot_particle_filter"))
    }

    func testTransportFailureStopsCollectionAndAttemptsAdapterReset() {
        var session = Session()
        let frames = replies
        var sent = [String]()
        XCTAssertThrowsError(try session.run(.sid807) { q in
            sent.append(q.rawValue)
            if q == .injection { throw DiagnosticError("Délai dépassé") }
            return try XCTUnwrap(frames[q.rawValue])
        })
        XCTAssertEqual(sent.suffix(3), ["21C7", "21C9", "ATD"])
    }
}
