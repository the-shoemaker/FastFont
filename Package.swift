// swift-tools-version: 6.2
import Foundation
import PackageDescription

// FASTFONT_DEV=1 adds the pictures and checks of DevTools.swift. Never give such a build to anybody.
let dev: [SwiftSetting] = ProcessInfo.processInfo.environment["FASTFONT_DEV"] == "1" ? [.define("DEV")] : []

let package = Package(
    name: "FastFont",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "FastFont", targets: ["FastFontApp"])],
    // Updates from GitHub, with a signed feed.
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4")],
    targets: [
        // Reading letters in pictures is all arithmetic: without -O the checks would take many minutes.
        .target(name: "FastFontCore", swiftSettings: [.unsafeFlags(["-enable-testing"]), .unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "FastFontApp", dependencies: ["FastFontCore", .product(name: "Sparkle", package: "Sparkle")], swiftSettings: [.swiftLanguageMode(.v5)] + dev,
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "FastFontCoreChecks", dependencies: ["FastFontCore"], swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-enable-testing"])]),
    ]
)
