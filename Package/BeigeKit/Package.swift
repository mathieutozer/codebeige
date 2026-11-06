// swift-tools-version: 6.2
import PackageDescription

enum Module: String, CaseIterable {
  case beigeKit = "BeigeKit"
  case beigeModels = "BeigeModels"
  case menuEditor = "MenuEditor"
  case classicRendering = "ClassicRendering"
  case rezGeneration = "RezGeneration"
  case viewEditor = "ViewEditor"
  case cuivEncoding = "CUIvEncoding"
  case cppGeneration = "CppGeneration"
  case graphqlEditor = "GraphQLEditor"
  case classicLivePreview = "ClassicLivePreview"
  case iconCatalog = "IconCatalog"
  case sourceEditor = "SourceEditor"
  case classicIcons = "ClassicIcons"
  case iconEditor = "IconEditor"

  var dependency: Target.Dependency { .byName(name: rawValue) }
}

extension Target.Dependency {
  static let tca: Target.Dependency = .product(
    name: "ComposableArchitecture",
    package: "swift-composable-architecture"
  )
  static let designSystem: Target.Dependency = .product(
    name: "DesignSystem",
    package: "swift-design-system"
  )
  static let inspectorKit: Target.Dependency = .product(
    name: "InspectorKit",
    package: "swift-inspector-kit"
  )
  static let brand: Target.Dependency = .product(
    name: "BeigeBrand",
    package: "BeigeEnvironment"
  )
  static let omnibox: Target.Dependency = .product(
    name: "Omnibox",
    package: "swift-omnibox"
  )
  static func local(_ module: Module) -> Self { module.dependency }
}

let package = Package(
  name: "BeigeKit",
  platforms: [.macOS("26.0")],
  products: Module.allCases.map { .library(name: $0.rawValue, targets: [$0.rawValue]) },
  dependencies: [
    .package(path: "../BeigeEnvironment"),
    .package(
      url: "https://github.com/pointfreeco/swift-composable-architecture",
      from: "1.17.0"
    ),
    .package(
      url: "https://github.com/pointfreeco/swift-snapshot-testing",
      from: "1.18.0"
    ),
    .package(url: "https://github.com/mathieutozer/swift-design-system.git", from: "0.1.0"),
    .package(url: "https://github.com/mathieutozer/swift-inspector-kit.git", from: "0.1.0"),
    .package(url: "https://github.com/mathieutozer/swift-omnibox.git", from: "0.1.0"),
    // Yoga flexbox layout engine (scaffolding for future canvas layout).
    // Declared but not yet imported by any target.
    .package(url: "https://github.com/facebook/yoga", from: "3.2.0"),
    // The C/C++ source editor: CodeEdit's editor, with tree-sitter
    // highlighting and a completion window clangd fills.
    .package(url: "https://github.com/CodeEditApp/CodeEditSourceEditor", from: "0.15.2"),
    // Its tree-sitter languages, pinned to the version it uses.
    .package(url: "https://github.com/CodeEditApp/CodeEditLanguages", exact: "0.1.20"),
  ],
  targets: [
    .target(
      name: "BeigeKit",
      // Xcode/Tuist automatically compile .metal files into the module's
      // resource bundle. Listing Shaders in resources duplicates that step.
      dependencies: [
        .product(name: "BeigeEnvironment", package: "BeigeEnvironment"),
        .brand,
        .local(.beigeModels),
        .local(.menuEditor),
        .local(.classicRendering),
        .local(.rezGeneration),
        .local(.cppGeneration),
        .local(.viewEditor),
        .local(.cuivEncoding),
        .local(.graphqlEditor),
        .local(.classicLivePreview),
        .local(.iconCatalog),
        .local(.iconEditor),
        .local(.classicIcons),
        .local(.sourceEditor),
        .tca,
        .designSystem,
        .inspectorKit,
        .omnibox,
      ]
    ),
    .target(
      name: "BeigeModels",
      dependencies: [
        .local(.classicIcons)
      ]
    ),
    .target(
      name: "MenuEditor",
      dependencies: [
        .local(.beigeModels),
        .local(.classicRendering),
        .tca,
        .designSystem,
      ]
    ),
    .target(
      name: "ClassicRendering",
      dependencies: [
        .local(.beigeModels)
      ],
      resources: [
        .process("Resources")
      ]
    ),
    .target(
      name: "RezGeneration",
      dependencies: [
        .brand,
        .local(.beigeModels),
        .local(.classicIcons),
        .local(.cuivEncoding),
      ]
    ),
    .target(
      name: "ViewEditor",
      dependencies: [
        .local(.beigeModels),
        .local(.classicRendering),
        .tca,
        .designSystem,
        .omnibox,
      ]
    ),
    .target(
      name: "CUIvEncoding",
      dependencies: [
        .local(.beigeModels)
      ]
    ),
    .target(
      name: "CppGeneration",
      dependencies: [
        .brand,
        .local(.beigeModels),
      ]
    ),
    .target(
      name: "GraphQLEditor",
      dependencies: [
        .brand,
        .local(.beigeModels),
        .tca,
        .designSystem,
        .inspectorKit,
      ]
    ),
    .target(
      name: "ClassicLivePreview",
      dependencies: [.brand]
    ),
    .target(
      name: "SourceEditor",
      dependencies: [
        .product(name: "CodeEditSourceEditor", package: "CodeEditSourceEditor"),
        .product(name: "CodeEditLanguages", package: "CodeEditLanguages"),
      ]
    ),
    .target(
      name: "ClassicIcons",
      dependencies: [.brand]
    ),
    .target(
      name: "IconEditor",
      dependencies: [
        .local(.beigeModels),
        .local(.classicIcons),
        .tca,
        .designSystem,
        .inspectorKit,
      ]
    ),
    .target(
      name: "IconCatalog",
      dependencies: [
        .brand,
        .local(.classicIcons),
        .tca,
        .designSystem,
      ]
    ),
    .testTarget(
      name: "BeigeKitTests",
      dependencies: [
        .local(.beigeKit),
        .local(.beigeModels),
        .local(.cppGeneration),
      ]
    ),
    .testTarget(
      name: "GraphQLEditorTests",
      dependencies: [
        .local(.graphqlEditor),
        .local(.beigeModels),
        .tca,
      ]
    ),
    .testTarget(
      name: "ClassicRenderingTests",
      dependencies: [
        .local(.classicRendering),
        .local(.beigeModels),
        .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
      ],
      exclude: ["__Snapshots__"]
    ),
    .testTarget(
      name: "ViewEditorTests",
      dependencies: [
        .local(.beigeModels),
        .local(.viewEditor),
        .tca,
      ]
    ),
  ]
)
