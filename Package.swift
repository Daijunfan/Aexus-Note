// swift-tools-version: 6.0
import PackageDescription
import Foundation

let package = Package(
    name: "AexusNotes",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AexusNotesApp", targets: ["AexusNotesApp"]),
        .executable(name: "aexus", targets: ["AexusCLI"]),
        .library(name: "AexusEngine", type: .dynamic, targets: ["AexusCore", "AexusGraph"])
    ],
    targets: [
        .target(
            name: "AexusCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "AexusEditor",
            dependencies: ["AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "AexusGraph",
            dependencies: ["AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "AexusWorkspace",
            dependencies: ["AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "AexusStudy",
            dependencies: ["AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "AexusNotesApp",
            dependencies: ["AexusCore", "AexusEditor", "AexusGraph", "AexusWorkspace", "AexusStudy"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "AexusCLI",
            dependencies: ["AexusCore", "AexusGraph"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AexusCoreTests",
            dependencies: ["AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AexusEditorTests",
            dependencies: ["AexusEditor", "AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AexusGraphTests",
            dependencies: ["AexusGraph", "AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AexusWorkspaceTests",
            dependencies: ["AexusWorkspace", "AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AexusStudyTests",
            dependencies: ["AexusStudy", "AexusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

// A distribution consumer owns the original launcher/UI module names. Excluding
// those targets here prevents duplicate modules while both executables consume
// the same dynamic product. Normal developer builds and all tests keep the full graph.
if ProcessInfo.processInfo.environment["AEXUS_DISTRIBUTION_ENGINE_ONLY"] == "1" {
    package.products = package.products.filter { $0.name == "AexusEngine" }
    package.targets = package.targets.filter { ["AexusCore", "AexusGraph"].contains($0.name) }
}
