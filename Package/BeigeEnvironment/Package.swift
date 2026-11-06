// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "BeigeEnvironment",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "BeigeEnvironment", targets: ["BeigeEnvironment"]),
    .library(name: "BeigeBrand", targets: ["BeigeBrand"]),
    .executable(name: "codebeige-setup", targets: ["BeigeSetup"]),
  ],
  targets: [
    // The names people see (AppBrand): the lowest module, so every other one can show them.
    .target(name: "BeigeBrand"),
    .target(name: "BeigeEnvironment", dependencies: ["BeigeBrand"]),
    .executableTarget(name: "BeigeSetup", dependencies: ["BeigeEnvironment"]),
    .testTarget(name: "BeigeEnvironmentTests", dependencies: ["BeigeEnvironment", "BeigeBrand"]),
  ]
)
