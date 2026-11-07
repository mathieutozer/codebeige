import ProjectDescription

let developmentTeam = "H23953S93T"
// The name people see: the .app's file name, the menu bar, the Dock, Finder and permission
// prompts. It matches AppBrand.name. The project, target and scheme are CodeBeige.
let appName = "Code Beige"
let bundleId = "com.tozer.codebeige"
let macOSVersion = "26.0"
// Sparkle's EdDSA public key (`generate_keys --account codebeige -p`).
let sparklePublicKey = "2TlTOCq5Td4hFFW8bGUGph4d9AFVoJCto3LUQQMB5ZY="
let swiftVersion = "6.0"

// MARK: - Embed the Git SHA into Info.plist
/// Puts `GitCommitSHA` into the app's Info.plist, marked `-dirty` when the tracked tree has
/// uncommitted changes outside Services/ (the website and service, which aren't in the app), so a
/// dev build can't pass for a clean commit (the release script refuses
/// to publish a dirty tree). A pre-build phase that edits the plist Xcode processes (Tuist's
/// generated `Derived/InfoPlists/CodeBeige-Info.plist`, declared as its output), never the copy in
/// the built app: editing that one after the fact breaks its signature on incremental builds.
/// It writes nothing when the SHA hasn't changed, so a no-change build does no work.
let embedGitSHAScript = TargetScript.pre(
  script: """
    set -e
    GIT_SHA=$(git -C "${SRCROOT}" rev-parse --short=9 HEAD 2>/dev/null || echo "unknown")
    if [ "$GIT_SHA" != "unknown" ] && ! git -C "${SRCROOT}" diff --quiet HEAD -- . ':(exclude)Services' 2>/dev/null; then
      GIT_SHA="${GIT_SHA}-dirty"
    fi
    case "$INFOPLIST_FILE" in
      /*) PLIST="$INFOPLIST_FILE" ;;
      *) PLIST="${SRCROOT}/${INFOPLIST_FILE}" ;;
    esac
    CURRENT=$(/usr/libexec/PlistBuddy -c "Print :GitCommitSHA" "$PLIST" 2>/dev/null || true)
    if [ "$CURRENT" = "$GIT_SHA" ]; then
      echo "Git SHA already $GIT_SHA; Info.plist input untouched"
      exit 0
    fi
    /usr/libexec/PlistBuddy -c "Set :GitCommitSHA $GIT_SHA" "$PLIST" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :GitCommitSHA string $GIT_SHA" "$PLIST"
    echo "Embedded Git SHA: $GIT_SHA"
    """,
  name: "Embed Git SHA",
  outputPaths: ["$(SRCROOT)/$(INFOPLIST_FILE)"],
  basedOnDependencyAnalysis: false
)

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
        // The release script sets the commit count; MARKETING_VERSION is App/Version.xcconfig's.
        "CURRENT_PROJECT_VERSION": "1",
      ]
      .automaticCodeSigning(devTeam: developmentTeam),
      xcconfig: "App/Version.xcconfig"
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
        // The release script sets the commit count; MARKETING_VERSION is App/Version.xcconfig's.
        "CURRENT_PROJECT_VERSION": "1",
      ]
      .automaticCodeSigning(devTeam: developmentTeam),
      xcconfig: "App/Version.xcconfig"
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
        "CFBundleShortVersionString": .string("$(MARKETING_VERSION)"),
        "CFBundleVersion": .string("$(CURRENT_PROJECT_VERSION)"),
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
        // Sparkle: an update must verify against this key, whose private half is only in the
        // release Mac's login keychain (account "codebeige"; see scripts/release.sh). SUFeedURL
        // is deliberately absent: AppUpdater gives Sparkle the feed (UpdatePolicy).
        "SUPublicEDKey": .string(sparklePublicKey),
        "SUEnableAutomaticChecks": .boolean(true),
      ]),
      sources: ["App/macOS/**"],
      resources: [
        .folderReference(path: "App/Resources/AgentSetup"),
        // The app icon: drawn in the app itself (~/code/Code Beige Icon), scaled up pixel for pixel.
        "App/Resources/Assets.xcassets",
      ],
      entitlements: "App/macOS/MacApp.entitlements",
      scripts: [embedGitSHAScript],
      dependencies: [
        .external(name: "BeigeKit"),
        .external(name: "BeigeEnvironment"),
        .external(name: "BeigeBrand"),
        .external(name: "InspectorKit"),
        .external(name: "IconCatalog"),
        .external(name: "DesignSystem"),
        .external(name: "Omnibox"),
        .external(name: "ComposableArchitecture"),
        .external(name: "Sparkle"),
      ],
      settings: appSettings
    )
  ]
)
