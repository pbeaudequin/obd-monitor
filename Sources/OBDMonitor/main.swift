import Foundation

let usage = """
Usage : obd-monitor check | identify | psa --confirm-sid807-br2
  check      Boîtier alimenté : version et tension à la prise (aucune requête au véhicule).
  identify   C4 stationnée, contact mis, moteur arrêté : liaison CAN et identifiants OBD du service 09.
  psa        À l’arrêt uniquement. Confirmer le SID807 BR2 indépendamment avant de lancer
             une lecture expérimentale des groupes C7, C9, CA, CB, CC et CD (réglages ELM par défaut).

Jumeler OBDII au Mac et fermer toute liaison du Pixel. Ne pas manipuler en roulant.
Captures locales : ~/Library/Application Support/obd-monitor/ (JSON et CSV, VIN masqué).
"""

func run(_ mode: Mode) throws {
    let adapter = Bluetooth()
    var session = Session()
    var failure: Error?
    do {
        defer { adapter.close() }
        try adapter.connect()
        try session.run(mode, request: adapter.request)
    } catch { failure = error }
    if !session.readings.isEmpty {
        for r in session.readings {
            print("\(r.command) : \(r.value ?? r.error ?? "indisponible")")
            for signal in r.signals ?? [] {
                let unit = signal.unit.map { " " + $0 } ?? ""
                let state = signal.label.map { " (\($0))" } ?? ""
                print("  \(signal.name) : \(signal.number)\(unit)\(state)")
            }
        }
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let directory = try session.export(in: root.appendingPathComponent("obd-monitor"))
        print("Relevés : \(directory.path)")
    }
    if let failure { throw failure }
    if session.readings.contains(where: { $0.error != nil }) {
        throw DiagnosticError("Session partielle : consulter les erreurs des relevés.")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty || args == ["--help"] || args == ["-h"] {
    print(usage)
} else if let mode = Mode(args) {
    do { try run(mode) }
    catch {
        FileHandle.standardError.write(Data("Erreur : \(error)\n".utf8))
        exit(1)
    }
} else {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(64)
}
