// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-pcb",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // Distances and areas are far too slow to try out without the optimiser
        .target(name: "PCBCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "NovrinPCB", dependencies: [
            "PCBCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "PCBCoreTests", dependencies: ["PCBCore"]),
        .testTarget(name: "NovrinPCBTests", dependencies: ["NovrinPCB"]),
    ],
    swiftLanguageModes: [.v6]
)
