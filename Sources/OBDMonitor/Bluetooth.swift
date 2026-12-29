import Foundation
import IOBluetooth

final class Bluetooth: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private var channel: IOBluetoothRFCOMMChannel?
    private var openStatus: IOReturn?
    private var closed = false
    private var buffer = Data()

    func connect() throws {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .filter { $0.name == "OBDII" }
        guard devices.count == 1, let device = devices.first else {
            throw DiagnosticError("Un seul appareil jumelé nommé OBDII est requis (trouvés : \(devices.count)).")
        }
        // Channel 1 was observed on this adapter. Prefer the advertised serial port when available.
        var id: BluetoothRFCOMMChannelID = 1
        if let service = device.getServiceRecord(for: IOBluetoothSDPUUID.uuid16(0x1101)) {
            guard service.getRFCOMMChannelID(&id) == 0, id != 0 else {
                throw DiagnosticError("Canal série Bluetooth indisponible.")
            }
        }
        let result = device.openRFCOMMChannelAsync(&channel, withChannelID: id, delegate: self)
        guard result == 0 else { throw DiagnosticError("Ouverture RFCOMM refusée (\(result)).") }
        try wait(seconds: 10, context: "Connexion Bluetooth") { openStatus != nil }
        guard openStatus == 0, channel != nil else {
            throw DiagnosticError("Échec RFCOMM : vérifier l’alimentation et déconnecter le Pixel.")
        }
    }

    func close() { channel?.close() }

    func request(_ query: Query) throws -> String {
        guard let channel, !closed else { throw DiagnosticError("Bluetooth déconnecté.") }
        buffer.removeAll(keepingCapacity: true)
        var command = Array((query.rawValue + "\r").utf8)
        let status = command.withUnsafeMutableBytes {
            channel.writeSync($0.baseAddress, length: UInt16($0.count))
        }
        guard status == 0 else { throw DiagnosticError("Émission RFCOMM impossible (\(status)).") }
        try wait(seconds: query == .engine ? 15 : 5, context: query.rawValue) { buffer.contains(62) }
        return String(decoding: buffer, as: UTF8.self)
    }

    private func wait(seconds: Double, context: String, until ready: () -> Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !ready() {
            if closed { throw DiagnosticError("\(context) : liaison Bluetooth interrompue.") }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                throw DiagnosticError("\(context) : délai dépassé. Session arrêtée sans relance.")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        openStatus = status
    }

    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) { closed = true }

    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard buffer.count + length <= 16384 else { closed = true; return }
        buffer.append(pointer.assumingMemoryBound(to: UInt8.self), count: length)
    }
}
