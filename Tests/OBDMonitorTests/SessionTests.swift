import Foundation
import XCTest
@testable import OBDMonitor

final class SessionTests: XCTestCase {
    // Synthetic replies only. Never copy vehicle captures into test fixtures.
    let replies = ["ATI": "ATI\rELM327 v1.5\r\r>", "ATRV": "ATRV\r12.7V\r\r>",
                   "0100": "0100\rSEARCHING...\r41 00 80 18 00 01 \r\r>",
                   "ATDP": "ATDP\rAUTO, ISO 15765-4 (CAN 11/500)\r\r>"]
    let vin = "0902\r014\r0: 49 02 01 31 32 33\r1: 34 35 36 37 38 39 41\r2: 42 43 44 45 46 47 48\r>"

    func testCheckDoesNotContactVehicle() throws {
        var session = Session()
        try session.run(.check) { command in
            XCTAssertTrue(["ATI", "ATRV"].contains(command.rawValue))
            return try XCTUnwrap(replies[command.rawValue])
        }
        XCTAssertEqual(session.readings.map(\.value), ["ELM327 v1.5", "12.7 V"])
    }

    func testOnlySupportedIdentifiersAndPrivateExports() throws {
        var session = Session()
        let frames = replies.merging(["0900": "49 00 44 00 00 00\r>", "0902": vin,
                                       "0906": "4906020000ABCD12345678\r>"]) { a, _ in a }
        try session.run(.identify) { try XCTUnwrap(frames[$0.rawValue]) }
        XCTAssertEqual(session.readings.last?.value, "0000ABCD ; 12345678")
        XCTAssertEqual(session.readings.first { $0.command == "0100" }?.value, "80180001")
        let dir = try session.export(in: FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = try Data(contentsOf: dir.appendingPathComponent("releves.json"))
        let rows = try JSONDecoder().decode([Reading].self, from: json)
        let masked = try XCTUnwrap(rows.first { $0.command == "0902" })
        XCTAssertNil(masked.raw)
        XCTAssertTrue(masked.value?.contains("masqué") == true)
        XCTAssertEqual(rows.first { $0.command == "0100" }?.raw, replies["0100"])
        let csv = try String(contentsOf: dir.appendingPathComponent("releves.csv"), encoding: .utf8)
        XCTAssertTrue(csv.contains("\"AUTO, ISO 15765-4 (CAN 11/500)\""))
        for text in [csv, String(decoding: json, as: UTF8.self)] {
            XCTAssertFalse(text.contains("123456789ABCDEFGH"))
            XCTAssertFalse(text.contains("31 32 33"))
        }
    }

    func testPaddedIdentifiers() throws {
        XCTAssertEqual(try Query.calibration.decode("013\r0: 49 04 01 43 41 4C\r1: 31 00 00 00 00 00 00\r2: 00 00 00 00 00 00\r>").summary, "CAL1")
        XCTAssertEqual(try Query.ecu.decode("49 0A 01 45 43 4D 2D 44 56 36 43 " + String(repeating: "20 ", count: 12) + "\r>").summary, "ECM-DV6C")
    }

    func testCANPaddingIsNotPartOfCalibrationIdentifier() throws {
        let reply = "0904\r013 \r0: 49 04 01 43 41 4C \r1: 30 31 32 33 34 35 36 \r2: 00 00 00 00 00 00 "
        XCTAssertEqual(try Query.calibration.decode(reply + "FF \r\r>").summary, "CAL0123456")
        XCTAssertThrowsError(try Query.calibration.decode(reply + "AB \r\r>"))
        XCTAssertThrowsError(try Query.calibration.decode(reply + "FF FF \r\r>"))
    }

    func testRejectsIncompleteInterleavedAndNegativeReplies() {
        for bad in [vin.replacingOccurrences(of: "1:", with: "2:"), String(vin.dropLast()),
                    vin.replacingOccurrences(of: "014", with: "013"), "NO DATA\r>", "7F 09 12\r>"] {
            XCTAssertThrowsError(try Query.vin.decode(bad))
        }
        XCTAssertThrowsError(try Query.supported.decode("490044000000\r490010000000\r>"))
        XCTAssertThrowsError(try Query.verification.decode("49060212345678>"))
        XCTAssertThrowsError(try Query.supported.decode("410080180001>"))
        XCTAssertThrowsError(try Query.protocolName.decode("AUTO>"))
    }

    func testDisconnectStopsFurtherRequests() {
        var session = Session()
        var sent = [String]()
        XCTAssertThrowsError(try session.run(.identify) { q in
            sent.append(q.rawValue)
            if q == .engine { throw DiagnosticError("Délai dépassé") }
            return try XCTUnwrap(replies[q.rawValue])
        })
        XCTAssertEqual(sent, ["ATI", "ATRV", "0100"])
        XCTAssertEqual(session.readings.last?.value, "12.7 V")
    }

    func testNoDataIsNotAValidIdentification() {
        var session = Session()
        XCTAssertThrowsError(try session.run(.identify) { q in
            if q == .supported { return "490000400000>" }
            if q == .ecu { return "NO DATA\r>" }
            return try XCTUnwrap(replies[q.rawValue])
        })
        XCTAssertEqual(session.readings.last?.error, "090A : NO DATA")
        XCTAssertNil(session.readings.last?.value)
    }
}
