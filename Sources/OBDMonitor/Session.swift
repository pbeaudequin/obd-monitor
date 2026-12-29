import Foundation

struct Reading: Codable {
    let timestamp: String
    let command: String
    let value: String?
    let error: String?
    let raw: String?
}

struct Session {
    private(set) var readings = [Reading]()

    mutating func run(identify: Bool, request: (Query) throws -> String) throws {
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        @discardableResult
        func measure(_ query: Query, optional: Bool = false) throws -> String? {
            let raw = try request(query)
            let timestamp = clock.string(from: Date())
            do {
                let value = try query.decode(raw)
                readings.append(Reading(timestamp: timestamp, command: query.rawValue,
                                        value: value, error: nil, raw: query == .vin ? nil : raw))
                return value
            } catch {
                readings.append(Reading(timestamp: timestamp, command: query.rawValue,
                                        value: nil, error: String(describing: error), raw: query == .vin ? nil : raw))
                if !optional { throw error }
                return nil
            }
        }
        try measure(.version)
        try measure(.voltage)
        guard identify else { return }
        try measure(.engine)
        try measure(.protocolName)
        guard let hex = try measure(.supported), let mask = UInt32(hex, radix: 16) else {
            throw DiagnosticError("Masque du service 09 illisible.")
        }
        var decoded = false
        for query in Query.identifiers {
            guard let pid = Int(query.rawValue.suffix(2), radix: 16), mask & (1 << (32 - pid)) != 0 else { continue }
            if try measure(query, optional: true) != nil, query != .vin { decoded = true }
        }
        guard decoded else { throw DiagnosticError("Aucun identifiant de calculateur exploitable (CALID, CVN ou nom).") }
    }

    func export(in root: URL) throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(readings).write(to: directory.appendingPathComponent("releves.json"), options: .atomic)
        // Keep the original frames in JSON. CSV is a one-line-per-query summary for spreadsheets.
        func cell(_ text: String) -> String {
            let prefix = text.first.map { "=+-@".contains($0) } == true ? "'" : ""
            return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var csv = "horodatage,commande,valeur,erreur\r\n"
        for r in readings {
            csv += [r.timestamp, r.command, r.value ?? "", r.error ?? ""].map(cell).joined(separator: ",") + "\r\n"
        }
        try csv.write(to: directory.appendingPathComponent("releves.csv"), atomically: true, encoding: .utf8)
        return directory
    }
}
