// swift-tools-version:5.9
// Open this file in Xcode or VS Code (Swift extension) to edit/debug.
// Use ./build.sh to produce the actual .app bundle.
import PackageDescription

let package = Package(
    name: "ExcelKeyTips",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ExcelKeyTips",
            path: "Sources/ExcelKeyTips",
            swiftSettings: [.unsafeFlags(["-Osize"])],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOKit"),
            ]
        ),
        // `swift test`. Uses Swift Testing (in the Command Line Tools), not XCTest.
        .testTarget(
            name: "ExcelKeyTipsTests",
            dependencies: ["ExcelKeyTips"],
            path: "Tests/ExcelKeyTipsTests"
        ),
    ]
)
