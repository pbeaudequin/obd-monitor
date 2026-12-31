import Foundation

struct Reading: Codable {
    let timestamp: String
    let command: String
    let value: String?
    let error: String?
    let raw: String?
    var signals: [Signal]?
}

enum Mode {
    case check, identify, sid807

    init?(_ args: [String]) {
        switch args {
        case ["check"]: self = .check
        case ["identify"]: self = .identify
        case ["psa", "--confirm-sid807-br2"]: self = .sid807
        default: return nil
        }
    }
}

struct Session {
    private(set) var readings = [Reading]()

    mutating func run(_ mode: Mode, request: (Query) throws -> String) throws {
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        @discardableResult
        func measure(_ query: Query, optional: Bool = false) throws -> String? {
            let raw = try request(query)
            let timestamp = clock.string(from: Date())
            do {
                let response = try query.decode(raw)
                readings.append(Reading(timestamp: timestamp, command: query.rawValue,
                                        value: response.summary, error: nil, raw: query == .vin ? nil : raw,
                                        signals: response.signals))
                return response.summary
            } catch {
                readings.append(Reading(timestamp: timestamp, command: query.rawValue,
                                        value: nil, error: String(describing: error), raw: query == .vin ? nil : raw))
                if !optional { throw error }
                return nil
            }
        }
        try measure(.version)
        try measure(.voltage)
        guard mode != .check else { return }
        if mode == .sid807 { try measure(.defaults) }
        try measure(.engine)
        try measure(.protocolName)
        if mode == .sid807 {
            try measure(.speed)
            // Route ISO-TP and flow control to the engine ECU, never broadcast service 21.
            do {
                for query in [Query.header, .receiver, .flowHeader, .flowData, .flowMode] {
                    try measure(query)
                }
                for group in Query.psaGroups { try measure(group, optional: true) }
            } catch {
                let failure = error
                do { try measure(.defaults) }
                catch { throw DiagnosticError("\(failure) Restauration ELM impossible : \(error)") }
                throw failure
            }
            try measure(.defaults)
            return
        }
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
        // Keep raw frames once in JSON. Expand PSA blocks into individual numeric CSV rows.
        func cell(_ text: String) -> String {
            let prefix = text.first.map { "=+-@".contains($0) } == true ? "'" : ""
            return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let expanded = readings.contains { $0.signals != nil }
        var csv = "horodatage,commande,valeur,erreur" + (expanded ? ",signal,unite,etat" : "") + "\r\n"
        for r in readings {
            if let signals = r.signals {
                for signal in signals {
                    let fields = [signal.name, signal.unit ?? "", signal.label ?? ""]
                    csv += "\(cell(r.timestamp)),\(cell(r.command)),\(signal.number),,"
                    csv += fields.map(cell).joined(separator: ",") + "\r\n"
                }
            } else {
                csv += [r.timestamp, r.command, r.value ?? "", r.error ?? ""].map(cell).joined(separator: ",")
                csv += expanded ? ",,,\r\n" : "\r\n"
            }
        }
        try csv.write(to: directory.appendingPathComponent("releves.csv"), atomically: true, encoding: .utf8)
        return directory
    }
}
