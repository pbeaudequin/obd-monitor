import Foundation

struct Signal: Codable {
    let name: String
    let value: Double
    let unit: String?
    let label: String?

    var number: String { String(format: "%.10g", value) }
}

struct SID807 {
    let length: Int
    let fields: [Field]

    struct Field {
        let name: String
        let start: Int
        let bytes: Int
        let bits: ClosedRange<Int>?
        let factor: Double
        let offset: Double
        let unit: String?
        let labels: [Int: String]

        // The source numbers bytes from 1, but individual bits from 0 (LSB).
        init(_ name: String, _ byte: Int, bytes: Int = 1, bits: ClosedRange<Int>? = nil,
             factor: Double = 1, offset: Double = 0, unit: String? = nil, labels: [Int: String] = [:]) {
            self.name = name
            self.start = byte - 1
            self.bytes = bytes
            self.bits = bits
            self.factor = factor
            self.offset = offset
            self.unit = unit
            self.labels = labels
        }

        func decode(_ payload: ArraySlice<UInt8>) -> Signal {
            let index = payload.startIndex + start
            var raw = 0
            for byte in payload[index..<(index + bytes)] { raw = (raw << 8) | Int(byte) }
            if let bits { raw = (raw >> bits.lowerBound) & ((1 << bits.count) - 1) }
            return Signal(name: name, value: Double(raw) * factor + offset, unit: unit, label: labels[raw])
        }
    }

    func decode(_ payload: ArraySlice<UInt8>) throws -> [Signal] {
        guard payload.count == length else {
            throw DiagnosticError("Bloc SID807 : \(payload.count) octets reçus, \(length) attendus.")
        }
        return fields.map { $0.decode(payload) }
    }
}
