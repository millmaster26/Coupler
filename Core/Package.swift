// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlasmaCore",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "PlasmaCore", targets: ["PlasmaCore"])],
    targets: [
        .target(name: "PlasmaCore", swiftSettings: [.unsafeFlags(["-Ounchecked"])]),
        .testTarget(name: "PlasmaCoreTests", dependencies: ["PlasmaCore"], exclude: ["slurm.sh"]),
    ],
    swiftLanguageModes: [.v5]
)
