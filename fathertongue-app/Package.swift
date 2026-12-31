// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FatherTongue",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "HaasCoreML", targets: ["HaasCoreML"]),
        .library(name: "FatherTongueCore", targets: ["FatherTongueCore"]),
        .executable(name: "fathertongue", targets: ["FatherTongueApp"]),
        .executable(name: "audio-probe", targets: ["AudioProbe"]),
        .executable(name: "core-tests", targets: ["CoreTests"]),
    ],
    targets: [
        .target(name: "CRing"),
        .target(name: "HaasCoreML", path: "Vendor/HaasCoreML", exclude: ["LICENSE", "UPSTREAM"],
                resources: [.copy("PrivacyInfo.xcprivacy")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "FatherTongueCore", dependencies: ["CRing"]),
        .executableTarget(name: "FatherTongueApp", dependencies: ["FatherTongueCore", "HaasCoreML"]),
        .executableTarget(name: "AudioProbe", dependencies: ["FatherTongueCore"]),
        .executableTarget(name: "CoreTests", dependencies: ["FatherTongueCore"], path: "Tests/FatherTongueCoreTests"),
    ]
)
