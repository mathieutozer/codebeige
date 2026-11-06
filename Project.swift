import ProjectDescription

let developmentTeam = "H23953S93T"
// The name people see: the .app's file name, the menu bar, the Dock, Finder and permission
// prompts. It matches AppBrand.name. The project, target and scheme are CodeBeige.
let appName = "Code Beige"
let bundleId = "com.tozer.codebeige"
let macOSVersion = "26.0"
let swiftVersion = "6.0"

let codeEditLinkerFlags = ["$(inherited)"] + ["CodeEditSourceEditor", "CodeEditTextView"].flatMap {
  ["-Wl,-force_load,$(BUILT_PRODUCTS_DIR)/\($0).framework/\($0)"]
}

let appSettings = Settings.settings(
  configurations: [
    .debug(
      name: "Debug",
      settings: [
        "SWIFT_VERSION": .string(swiftVersion),
        // A stable signing identity, so Screen Recording and Accessibility
        // grants (used by the emulator mirror and MCP tools) survive rebuilds.
        "CODE_SIGN_IDENTITY": "Apple Development",
        "ENABLE_HARDENED_RUNTIME": "YES",
        "ENABLE_USER_SELECTED_FILES": "readwrite",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        // Packages link as static libraries, and the linker drops objects
        // that hold only Objective-C categories. The CodeEdit editor
        // overrides loadView, mouse and key handling in extensions.
        "OTHER_LDFLAGS": .array(codeEditLinkerFlags),
      ]
      .automaticCodeSigning(devTeam: developmentTeam)
    ),
    .release(
      name: "Release",
      settings: [
        "SWIFT_VERSION": .string(swiftVersion),
        "ENABLE_HARDENED_RUNTIME": "YES",
        "ENABLE_USER_SELECTED_FILES": "readwrite",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        // Packages link as static libraries, and the linker drops objects
        // that hold only Objective-C categories. The CodeEdit editor
        // overrides loadView, mouse and key handling in extensions.
        "OTHER_LDFLAGS": .array(codeEditLinkerFlags),
      ]
      .automaticCodeSigning(devTeam: developmentTeam)
    ),
  ]
)

let project = Project(
  name: "CodeBeige",
  targets: [
    .target(
      name: "CodeBeige",
      destinations: .macOS,
      product: .app,
      productName: appName,
      bundleId: bundleId,
      deploymentTargets: .macOS(macOSVersion),
      infoPlist: .extendingDefault(with: [
        // Supporter links; the scheme must match AppBrand.urlScheme.
        "CFBundleURLTypes": .array([
          .dictionary([
            "CFBundleURLName": .string("\(bundleId).supporter"),
            "CFBundleURLSchemes": .array([.string("codebeige")]),
          ])
        ]),
        // Documents are Name.beige (DocumentFile).
        "CFBundleDocumentTypes": .array([
          .dictionary([
            "CFBundleTypeName": .string("\(appName) Document"),
            "CFBundleTypeRole": .string("Editor"),
            "LSHandlerRank": .string("Owner"),
            "LSItemContentTypes": .array([.string("com.tozer.codebeige.document")]),
          ])
        ]),
        "UTExportedTypeDeclarations": .array([
          .dictionary([
            "UTTypeIdentifier": .string("com.tozer.codebeige.document"),
            "UTTypeDescription": .string("\(appName) Document"),
            "UTTypeConformsTo": .array([.string("public.json")]),
            "UTTypeTagSpecification": .dictionary([
              "public.filename-extension": .array([.string("beige")])
            ]),
          ])
        ]),
        "NSSupportsAutomaticTermination": .boolean(true),
        "NSSupportsSuddenTermination": .boolean(false),
        "NSLocalNetworkUsageDescription": .string(
          "\(appName) finds Classic Macs on your network and copies builds to them."),
        "NSBonjourServices": .array([.string("_ssh._tcp"), .string("_afpovertcp._tcp")]),
        "NSAppTransportSecurity": .dictionary([
          "NSAllowsArbitraryLoads": .boolean(true)
        ]),
      ]),
      sources: ["App/macOS/**"],
      resources: [
        .folderReference(path: "App/Resources/AgentSetup"),
        // The app icon: drawn in the app itself (~/code/Code Beige Icon), scaled up pixel for pixel.
        "App/Resources/Assets.xcassets",
      ],
      entitlements: "App/macOS/MacApp.entitlements",
      dependencies: [
        .external(name: "BeigeKit"),
        .external(name: "BeigeEnvironment"),
        .external(name: "BeigeBrand"),
        .external(name: "InspectorKit"),
        .external(name: "IconCatalog"),
        .external(name: "DesignSystem"),
        .external(name: "Omnibox"),
        .external(name: "ComposableArchitecture"),
      ],
      settings: appSettings
    )
  ]
)
