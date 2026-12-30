// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PromptFloat",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PromptFloat", targets: ["PromptFloat"])
    ],
    targets: [
        .binaryTarget(
            name: "CTinyTranslate",
            path: "Vendor/TinyTranslate.xcframework"
        ),
        .executableTarget(
            name: "PromptFloat",
            dependencies: ["CTinyTranslate"],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Security"),
                .linkedLibrary("sqlite3"),
                .linkedLibrary("z")
            ]
        ),
        .testTarget(
            name: "PromptFloatTests",
            dependencies: ["PromptFloat"]
        )
    ],
    swiftLanguageModes: [.v5]
)
