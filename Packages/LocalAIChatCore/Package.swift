// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalAIChatCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "LACModels", targets: ["LACModels"]),
        .library(name: "LANetworking", targets: ["LANetworking"]),
        .library(name: "LAPersistence", targets: ["LAPersistence"]),
        .library(name: "LAAudio", targets: ["LAAudio"]),
        .library(name: "LAFeatureState", targets: ["LAFeatureState"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1")
    ],
    targets: [
        .target(
            name: "LACModels",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "LANetworking",
            dependencies: ["LACModels"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "LAPersistence",
            dependencies: [
                "LACModels",
                .product(name: "GRDB", package: "GRDB.swift")
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "LAAudio",
            dependencies: ["LACModels"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "LAFeatureState",
            dependencies: ["LACModels", "LANetworking", "LAPersistence", "LAAudio"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LACModelsTests",
            dependencies: ["LACModels"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LANetworkingTests",
            dependencies: ["LANetworking"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LAPersistenceTests",
            dependencies: ["LAPersistence"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LAAudioTests",
            dependencies: ["LAAudio"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LAFeatureStateTests",
            dependencies: ["LAFeatureState"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
