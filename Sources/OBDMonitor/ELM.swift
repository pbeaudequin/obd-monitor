import Foundation

struct DiagnosticError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// Only these read requests can reach the Bluetooth transport.
enum Query: String {
    case version = "ATI", voltage = "ATRV", protocolName = "ATDP"
    case engine = "0100", supported = "0900", vin = "0902"
    case calibration = "0904", verification = "0906", ecu = "090A"

    static let identifiers: [Query] = [.vin, .calibration, .verification, .ecu]

    func decode(_ raw: String) throws -> String {
        let invalid = DiagnosticError("\(rawValue) : réponse invalide ou ambiguë")
        guard raw.last == ">", !raw.dropLast().contains(">") else { throw invalid }
        var lines = raw.dropLast().split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.first?.uppercased() == rawValue { lines.removeFirst() }
        if lines.first == "SEARCHING..." { lines.removeFirst() }
        guard let first = lines.first else { throw invalid }
        if ["NO DATA", "UNABLE TO CONNECT", "CAN ERROR", "STOPPED", "?"].contains(first) {
            throw DiagnosticError("\(rawValue) : \(first)")
        }
        switch self {
        case .version:
            guard lines.count == 1, first.uppercased().contains("ELM327") else { throw invalid }
            return first
        case .voltage:
            guard lines.count == 1, first.last == "V", let volts = Double(first.dropLast()),
                  volts.isFinite, volts > 0 else { throw invalid }
            return "\(volts) V"
        case .protocolName:
            guard lines.count == 1, first.contains("15765-4"), first.contains("11/500") else {
                throw DiagnosticError("ATDP : protocole CAN 11 bits / 500 kbit/s de la C4 non confirmé")
            }
            return first
        default: break
        }

        // ELM CAN auto-format, headers off: either one line or length + 0:, 1:, ...
        // Never concatenate independent ECU replies or accept a truncated ISO-TP message.
        var hex = ""
        var expectedLength: Int?
        if lines.count == 1 {
            hex = first.replacingOccurrences(of: " ", with: "")
        } else {
            guard first.count == 3, let length = Int(first, radix: 16) else { throw invalid }
            expectedLength = length
            for (index, line) in lines.dropFirst().enumerated() {
                let prefix = String(index % 16, radix: 16, uppercase: true) + ":"
                guard line.uppercased().hasPrefix(prefix) else { throw invalid }
                hex += line.dropFirst(prefix.count).replacingOccurrences(of: " ", with: "")
            }
        }
        guard hex.count.isMultiple(of: 2), hex.allSatisfy(\.isHexDigit),
              expectedLength == nil || expectedLength == hex.count / 2 else { throw invalid }
        var bytes = [UInt8]()
        var rest = hex[...]
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16) else { throw invalid }
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        guard bytes.count >= 3, bytes[0] == (self == .engine ? 0x41 : 0x49),
              bytes[1] == UInt8(rawValue.suffix(2), radix: 16) else { throw invalid }
        if self == .engine || self == .supported {
            guard bytes.count == 6 else { throw invalid }
            return String(hex.dropFirst(4)).uppercased()
        }
        let count = Int(bytes[2])
        let width: Int
        switch self {
        case .vin: width = 17
        case .calibration: width = 16
        case .verification: width = 4
        case .ecu: width = 20
        default: throw invalid
        }
        guard count > 0, bytes.count == 3 + count * width else { throw invalid }
        if self == .vin {
            let vin = String(decoding: bytes.dropFirst(3), as: UTF8.self)
            guard count == 1, vin.allSatisfy({ "0123456789ABCDEFGHJKLMNPRSTUVWXYZ".contains($0) }) else { throw invalid }
            return "VIN lu (17 caractères, masqué)"
        }
        var values = [String]()
        for start in stride(from: 3, to: bytes.count, by: width) {
            let field = bytes[start..<(start + width)]
            if self == .verification {
                values.append(field.map { String(format: "%02X", $0) }.joined())
            } else {
                guard field.allSatisfy({ $0 == 0 || (32...126).contains($0) }) else { throw invalid }
                let text = String(decoding: field, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
                guard !text.isEmpty, !text.contains("\0") else { throw invalid }
                values.append(text)
            }
        }
        return values.joined(separator: " ; ")
    }
}
