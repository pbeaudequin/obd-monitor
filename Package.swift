// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "obd-monitor",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "obd-monitor", targets: ["OBDMonitor"])],
    targets: [
        .executableTarget(name: "OBDMonitor"),
        .testTarget(name: "OBDMonitorTests", dependencies: ["OBDMonitor"])
    ]
)
