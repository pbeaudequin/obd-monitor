# obd-monitor

[![Swift tests](https://github.com/pbeaudequin/obd-monitor/actions/workflows/swift.yml/badge.svg)](https://github.com/pbeaudequin/obd-monitor/actions/workflows/swift.yml)

A read-only macOS command-line tool for checking a Bluetooth ELM327 adapter and identifying an engine control unit (ECU) over standard OBD-II. It uses Apple's IOBluetooth framework and has no third-party dependencies. Terminal messages are in French.

Use `check` to distinguish a Bluetooth or adapter problem from a vehicle communication problem. Use `identify` to request the ECU name and calibration details. Neither command clears fault codes, changes vehicle settings, or accepts arbitrary diagnostic commands.

## Quick start

Requires macOS 13 or later, Swift 5.9 or later, and Xcode or the Xcode Command Line Tools. You can build and run the tests without a vehicle.

```sh
git clone https://github.com/pbeaudequin/obd-monitor.git
cd obd-monitor
swift build
swift test
swift run obd-monitor --help
```

1. Park safely, apply the parking brake and switch the ignition off. Plug the adapter into the diagnostic socket. Follow the vehicle and adapter manuals.
2. In **System Settings → Bluetooth**, pair the adapter. The Mac must have exactly one paired device named `OBDII`. Disconnect any phone or app using it. Allow Bluetooth access for your terminal if prompted.
3. With the adapter powered, run `swift run obd-monitor check`. It reads only the adapter's reported version (`ATI`) and supply voltage (`ATRV`). A successful check does not establish that the ECU is reachable.
4. Switch the ignition on without starting the engine. Run `swift run obd-monitor identify`. Switch the ignition off after the short check and unplug the adapter when done.

Do not operate the tool while driving. Some diagnostic ports stay powered when parked. Leaving an adapter connected can drain the battery and expose a Bluetooth interface. Treat the voltage as an indication, not a battery or alternator test.

## Compatibility and limits

| Component | What is known |
| --- | --- |
| Super Mini Bluetooth ELM327 reporting v2.1 | Bluetooth Classic serial communication (RFCOMM, channel 1) worked in a separate Mac test. The version string alone does not establish adapter capabilities. |
| Citroën C4 II 1.6 HDi 115 (2014) | A separate test confirmed standard engine data over ISO 15765-4 CAN, 11-bit identifiers at 500 kbit/s. This CLI's full identification sequence has not yet been verified on the car. |
| Other vehicles and adapters | Untested. `identify` requires the same CAN profile, ELM automatic formatting with headers off, and service 09 support. BLE-only, Wi-Fi and USB adapters are not supported. |

`identify` checks engine communication (`0100`) and the detected protocol (`ATDP`), then uses the `0900` support mask to request only advertised fields:

| Request | Field |
| --- | --- |
| `0902` | VIN format check, masked in output |
| `0904` | Calibration identifiers (CALID) |
| `0906` | Calibration verification numbers (CVN) |
| `090A` | ECU name |

A VIN alone does not count as ECU identification. `NO DATA`, a timeout or an ambiguous multi-ECU response is not proof of a fault. Look at the command that failed. If `check` succeeds but `identify` fails, verify ignition state, protocol and adapter formatting. This is not a manufacturer diagnostic suite or a general vehicle health check.

## Experimental PSA snapshot (SID807 BR2 only)

Use `swift run obd-monitor psa --confirm-sid807-br2` **only while parked**, with the parking brake applied, after independently verifying the exact engine ECU (e.g. diagnostic report or ECU label). The flag is your confirmation, not auto-detection. The engine code, CAN protocol and a successful `identify` alone do not prove this variant. Never run alongside a trip recorder. This command has been tested with synthetic data only.

The tool checks CAN 11/500 and requires a valid zero speed reading before switching the adapter to physical addressing (request `6A8`, reply `688`, custom ISO-TP flow control). It takes **one snapshot**, without opening an extended session, trying other addresses, changing ECU settings or clearing faults. It issues `ATD` to restore adapter defaults before the checks and after custom routing, not to preserve custom settings. If interrupted or disconnected, power-cycle the adapter before reuse.

| Read | Candidate signals |
| --- | --- |
| `21 C7` | Battery charge target, state of charge, alternator, Stop & Start state |
| `21 C9` | Fuel rail target and measurement, four injector correction factors and injection times |
| `21 CA` | Boost and EGR targets and feedback, air flow |
| `21 CB` | Soot, ash, differential pressure, additive volume, regeneration flags and distances |
| `21 CC` | Battery voltage, pedals, starter and oil switch |
| `21 CD` | Coolant, fans, A/C pressure, oil temperature, pressure status and level signal |

A block must have the matching `61` response, local identifier and exact record length. Unsupported or malformed blocks are reported separately, not filled with zeroes. A transport failure ends collection. JSON keeps the raw frame and numeric `signals` for each successful block; CSV adds `signal,unite,etat` when signals are available, with one row per field. Fields in a block share a timestamp; blocks are read sequentially. Unknown state codes retain their number without a label. Missing units are intentional. The community definitions may contain incorrect scaling or undocumented sentinel values: compare with known OBD readings and a workshop diagnostic before interpreting results.

Source: [PSA-RE, HDI_SID807_BR2](https://github.com/prototux/PSA-RE/tree/b4f092cdd1f8001bb20d1d11861ddaf6c6c76ef2/diag/AEE2004.ev/CMM/HDI_SID807_BR2), `ecu.yml` and the six `lids/*.yml` records. The adapted table in `SID807Records.swift` is covered by [Apache 2.0](LICENSE-PSA-RE). Adapter commands: [ELM327 datasheet, CAN flow control](https://elmelectronics.com/wp-content/uploads/2020/05/ELM327DSL.pdf).

## Output and privacy

When readings are available, the tool prints the session directory under `~/Library/Application Support/obd-monitor/`. Each run gets a separate directory. `releves.csv` summarizes timestamped readings and errors. `releves.json` also includes the raw replies, except the VIN request (`0902`), whose raw reply is omitted even on a decoding error.

Exports stay on the Mac. **Keep them private:** other replies, calibration details and timestamps may still identify a vehicle or session. Use synthetic data for issues and tests. Do not upload logs, registration plates, VINs or diagnostic reports.

Exit codes: `0` success, `1` failed or partial session, `64` invalid arguments. A partial session can still produce useful files. The offline tests use synthetic replies and never require a Bluetooth connection.

## Road sample

[Citroën C4 with Stop & Start](samples/c4-stop-start.csv) contains 3,062 readings from a separate read-only road test, not the output of `check` or `identify`. `elapsed_ms` is the time since the first reading, including the initial idle. No wall-clock timestamps, vehicle identifiers or coordinates are included.

Each row represents one reading. Signals in a `cycle` were sampled sequentially, not simultaneously. Slower signals are absent from some cycles; the last cycle is partial. `map_abs` is absolute intake pressure. `ATRV` measures voltage at the adapter and `0142` reports ECU voltage.

Stop & Start activation was confirmed during the drive. Zero RPM in cycles 342–354, 403–404 and 466–468 is consistent with automatic stops. The sample does not include a dedicated Stop & Start status signal.
## License

[MIT](LICENSE)
