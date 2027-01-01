// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SwiftDictation",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        /// Recording, transcription providers and text insertion, without UI.
        .library(name: "SwiftDictation", targets: ["SwiftDictation"]),
        /// SwiftUI controls and settings on top of SwiftDictation, which it re-exports.
        .library(name: "SwiftDictationUI", targets: ["SwiftDictationUI"]),
    ],
    targets: [
        .target(name: "SwiftDictation"),
        .target(name: "SwiftDictationUI", dependencies: ["SwiftDictation"]),
        .testTarget(name: "SwiftDictationTests", dependencies: ["SwiftDictation"]),
    ]
)
