// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SYSPULSE",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SYSPULSE", targets: ["SYSPULSE"])
    ],
    targets: [
        .executableTarget(
            name: "SYSPULSE",
            path: "Sources/SYSPULSE",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("LocalAuthentication")
            ]
        )
    ]
)
