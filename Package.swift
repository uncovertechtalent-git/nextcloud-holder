// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NextcloudHolder",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "NextcloudHolder", targets: ["NextcloudHolder"])
    ],
    targets: [
        // Platform-free logic (config, routing). A later Windows or Linux shell reuses the same rules.
        .target(name: "HolderCore"),
        // The macOS shell: AppKit window, one WKWebView per Nextcloud app.
        .executableTarget(name: "NextcloudHolder", dependencies: ["HolderCore"]),
        .testTarget(name: "HolderCoreTests", dependencies: ["HolderCore"]),
    ]
)
