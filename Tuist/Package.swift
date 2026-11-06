// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "BeigeDependencies",
  platforms: [.macOS("26.0")],
  dependencies: [
    .package(path: "../Package/BeigeKit"),
    .package(path: "../Package/BeigeEnvironment"),
    .package(url: "https://github.com/mathieutozer/swift-design-system.git", from: "0.1.0"),
    .package(url: "https://github.com/mathieutozer/swift-omnibox.git", from: "0.1.0"),
    .package(url: "https://github.com/mathieutozer/swift-inspector-kit.git", from: "0.1.0"),
    .package(
      url: "https://github.com/pointfreeco/swift-composable-architecture",
      from: "1.17.0"
    ),
    // Transitive deps declared by BeigeKit's own Package.swift — surfaced here so
    // Tuist can resolve every product the local package references.
    .package(
      url: "https://github.com/pointfreeco/swift-snapshot-testing",
      from: "1.18.0"
    ),
    .package(url: "https://github.com/facebook/yoga", from: "3.2.0"),
    .package(url: "https://github.com/CodeEditApp/CodeEditSourceEditor", from: "0.15.2"),
    .package(url: "https://github.com/CodeEditApp/CodeEditLanguages", exact: "0.1.20"),
    // In-app updates (App/macOS/Updates/AppUpdater.swift); the same major line as Merrimo's.
    .package(url: "https://github.com/sparkle-project/Sparkle", .upToNextMajor(from: "2.10.0")),
  ]
)
