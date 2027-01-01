// swift-tools-version:6.0
//
// reminders-mcp: a local, stdio-only MCP server for Apple Reminders (macOS).
//
// Module layout:
//   RemindersCore      Platform-independent logic: configuration, safety policy,
//                      date handling, JSON shapes, tool schemas and the tool service.
//                      Builds and is unit-tested on macOS and Linux.
//   RemindersEventKit  The only module that talks to EventKit (macOS only).
//   RemindersMCP       The MCP protocol layer (official MCP Swift SDK, stdio transport).
//   RemindersAgent     Local XPC link between the stdio bridge and the background agent (macOS).
//   RemindersApp       The SwiftUI settings window (macOS).
//   reminders-mcp      The single executable: settings app, --stdio bridge, --agent, CLI modes.

import Foundation
import PackageDescription

// Absolute path of the Info.plist that is embedded into the binary's __TEXT,__info_plist
// section. macOS (TCC) reads the Reminders usage descriptions from there.
let infoPlistPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Support/Info.plist")
    .path

let package = Package(
    name: "reminders-mcp",
    platforms: [
        // The MCP Swift SDK 1.x requires macOS 15. Keep in step with LSMinimumSystemVersion in
        // Support/Info.plist and the build triple in scripts/build-app.sh.
        .macOS(.v15)
    ],
    products: [
        .executable(name: "reminders-mcp", targets: ["reminders-mcp"])
    ],
    dependencies: [
        // Official MCP Swift SDK. 1.0.0 implements protocol revision 2026-07-28 and
        // the older handshake revisions (2024-11-05 to 2025-11-25). See docs/ASSUMPTIONS.md.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
        // Used only to route the SDK's log output to stderr (stdout carries protocol only).
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
    ],
    targets: [
        .target(
            name: "RemindersCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "RemindersEventKit",
            dependencies: ["RemindersCore"],
            // EventKit's Objective-C types are not Sendable; the store is confined to an
            // actor and the Swift 5 language mode avoids false-positive strict-concurrency
            // errors on the imported completion-handler APIs.
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("EventKit", .when(platforms: [.macOS]))]
        ),
        .target(
            name: "RemindersMCP",
            dependencies: [
                "RemindersCore",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "Logging", package: "swift-log"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "RemindersAgent",
            dependencies: ["RemindersCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("ServiceManagement", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS])),
            ]
        ),
        .target(
            name: "RemindersApp",
            dependencies: ["RemindersCore", "RemindersEventKit", "RemindersAgent"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("ServiceManagement", .when(platforms: [.macOS]))]
        ),
        .executableTarget(
            name: "reminders-mcp",
            dependencies: [
                "RemindersCore", "RemindersEventKit", "RemindersMCP", "RemindersAgent", "RemindersApp",
            ],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(
                    [
                        "-Xlinker", "-sectcreate",
                        "-Xlinker", "__TEXT",
                        "-Xlinker", "__info_plist",
                        "-Xlinker", infoPlistPath,
                    ],
                    .when(platforms: [.macOS])
                )
            ]
        ),
        .testTarget(
            name: "RemindersCoreTests",
            dependencies: ["RemindersCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
