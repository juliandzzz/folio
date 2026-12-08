// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Folio",
    defaultLocalization: "en",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "Folio", targets: ["FolioApp"]),
        .library(name: "FolioCore", targets: ["FolioCore"]),
    ],
    targets: [
        .target(
            name: "CFolioCore",
            path: "Sources/CFolioCore",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include")
            ]
        ),
        .target(
            name: "FolioCore",
            dependencies: ["CFolioCore"],
            path: "Sources/FolioCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Lcrates/folio-core/target/release",
                    "-lfolio_core",
                    "-lsqlite3"
                ])
            ]
        ),
        .executableTarget(
            name: "FolioApp",
            dependencies: ["FolioCore"],
            path: "Sources/FolioApp",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Lcrates/folio-core/target/release",
                    "-lfolio_core",
                    "-lsqlite3"
                ]),
                .linkedFramework("Cocoa"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("AppIntents"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "FolioCoreTests",
            dependencies: ["FolioCore"],
            path: "Tests/FolioCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Lcrates/folio-core/target/release",
                    "-lfolio_core",
                    "-lsqlite3"
                ])
            ]
        ),
    ]
)
