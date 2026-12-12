// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ELFMN1",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MN1", targets: ["MN1"]),
        .library(name: "ELFMN1", targets: ["ELFMN1"]),
        .executable(name: "head-pose", targets: ["HeadPose"])
    ],
    targets: [
        .target(name: "MN1",
                publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("AppKit"),
                                 .linkedFramework("CoreGraphics"), .linkedFramework("CoreFoundation")]),
        .target(name: "ELFMN1", dependencies: ["MN1"], path: "swift"),
        .executableTarget(name: "HeadPose", dependencies: ["ELFMN1"], path: "examples/HeadPose"),
        .testTarget(name: "ELFMN1Tests", dependencies: ["ELFMN1", "MN1"], path: "tests/Swift")
    ],
    cLanguageStandard: .c11
)
