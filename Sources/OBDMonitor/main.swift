import Foundation

let usage = """
Usage : obd-monitor check | identify
  check      Boîtier alimenté : version et tension à la prise (aucune requête au véhicule).
  identify   C4 stationnée, contact mis, moteur arrêté : liaison CAN et identifiants OBD du service 09.

Jumeler OBDII au Mac et fermer toute liaison du Pixel. Ne pas manipuler en roulant.
Captures locales : ~/Library/Application Support/obd-monitor/ (JSON et CSV, VIN masqué).
"""

func run(identify: Bool) throws {
    let adapter = Bluetooth()
    var session = Session()
    var failure: Error?
    do {
        defer { adapter.close() }
        try adapter.connect()
        try session.run(identify: identify, request: adapter.request)
    } catch { failure = error }
    if !session.readings.isEmpty {
        for r in session.readings {
            print("\(r.command) : \(r.value ?? r.error ?? "indisponible")")
        }
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let directory = try session.export(in: root.appendingPathComponent("obd-monitor"))
        print("Relevés : \(directory.path)")
    }
    if let failure { throw failure }
    if session.readings.contains(where: { $0.error != nil }) {
        throw DiagnosticError("Identification partielle : certaines réponses annoncées sont indisponibles.")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args {
case [], ["--help"], ["-h"]:
    print(usage)
case ["check"], ["identify"]:
    do { try run(identify: args == ["identify"]) }
    catch {
        FileHandle.standardError.write(Data("Erreur : \(error)\n".utf8))
        exit(1)
    }
default:
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(64)
}
