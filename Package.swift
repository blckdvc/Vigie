// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Vigie",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        // IOKit's SMART user clients are COM-style plug-ins: reached from C.
        .target(name: "CSMART", path: "Sources/CSMART"),
        .executableTarget(
            name: "Vigie",
            dependencies: ["CSMART", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Vigie",
            linkerSettings: [
                // Sparkle.framework is embedded in Contents/Frameworks by build.sh.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ]
)
