import Foundation

public struct BeigeProject: Codable, Equatable, Sendable {
  public var version: Int
  /// The Classic SDK version the project works with ("0.2.0"), or nil when it
  /// isn't pinned. Code Beige and the SDK build it only with an SDK that satisfies it.
  public var sdk: String?
  public var appInfo: AppInfo
  public var menus: [MenuDefinition]
  public var windows: [WindowDefinition]
  public var bindings: [BindingDefinition]
  public var actions: [ActionDefinition]
  public var prototypeViews: [ViewDefinition]
  public var graphql: GraphQLConfig?
  public var buildSettings: BuildSettings
  public var packages: [PackageReference]
  /// Classic SDK libraries the app links, by name: "Emoji" is ClassicSDK::Emoji.
  public var libraries: [String]
  public var icons: [IconDefinition]
  /// False for an app that keeps its own Rez files, like a plain Retro68
  /// project: Code Beige builds, runs and deploys it but generates nothing.
  public var generatesResources: Bool
  /// What it builds; most projects are applications.
  public var product: ProductKind

  /// All views across all windows, flattened.
  public var allViews: [ViewDefinition] {
    windows.flatMap(\.views) + prototypeViews
  }

  public init(
    version: Int = 2,
    sdk: String? = nil,
    appInfo: AppInfo = AppInfo(),
    menus: [MenuDefinition] = [],
    windows: [WindowDefinition] = [],
    bindings: [BindingDefinition] = [],
    actions: [ActionDefinition] = [],
    prototypeViews: [ViewDefinition] = [],
    graphql: GraphQLConfig? = nil,
    buildSettings: BuildSettings = BuildSettings(),
    packages: [PackageReference] = [],
    libraries: [String] = [],
    icons: [IconDefinition] = [],
    generatesResources: Bool = true,
    product: ProductKind = .application
  ) {
    self.version = version
    self.sdk = sdk
    self.appInfo = appInfo
    self.menus = menus
    self.windows = windows
    self.bindings = bindings
    self.actions = actions
    self.prototypeViews = prototypeViews
    self.graphql = graphql
    self.buildSettings = buildSettings
    self.packages = packages
    self.libraries = libraries
    self.icons = icons
    self.generatesResources = generatesResources
    self.product = product
  }

  /// Custom decoder for backward compatibility.
  /// v1 documents have a flat `views` array; v2+ use `windows`.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    version = try container.decode(Int.self, forKey: .version)
    sdk = try container.decodeIfPresent(String.self, forKey: .sdk)
    appInfo = try container.decode(AppInfo.self, forKey: .appInfo)
    menus = try container.decode([MenuDefinition].self, forKey: .menus)
    bindings = try container.decodeIfPresent([BindingDefinition].self, forKey: .bindings) ?? []
    actions = try container.decodeIfPresent([ActionDefinition].self, forKey: .actions) ?? []
    prototypeViews =
      try container.decodeIfPresent([ViewDefinition].self, forKey: .prototypeViews) ?? []
    graphql = try container.decodeIfPresent(GraphQLConfig.self, forKey: .graphql)
    buildSettings = try container.decodeIfPresent(BuildSettings.self, forKey: .buildSettings) ?? BuildSettings()
    packages = try container.decodeIfPresent([PackageReference].self, forKey: .packages) ?? []
    icons = try container.decodeIfPresent([IconDefinition].self, forKey: .icons) ?? []
    libraries = try container.decodeIfPresent([String].self, forKey: .libraries) ?? []
    generatesResources = try container.decodeIfPresent(Bool.self, forKey: .generatesResources) ?? true
    product = try container.decodeIfPresent(ProductKind.self, forKey: .product) ?? .application

    if let w = try container.decodeIfPresent([WindowDefinition].self, forKey: .windows) {
      windows = w
    } else {
      // Migrate v1 flat views into a default window
      let legacyViews =
        try container.decodeIfPresent([ViewDefinition].self, forKey: .legacyViews) ?? []
      windows =
        legacyViews.isEmpty
        ? []
        : [.defaultWindow(views: legacyViews)]
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encodeIfPresent(sdk, forKey: .sdk)
    try container.encode(appInfo, forKey: .appInfo)
    try container.encode(menus, forKey: .menus)
    try container.encode(windows, forKey: .windows)
    try container.encode(bindings, forKey: .bindings)
    try container.encode(actions, forKey: .actions)
    if !prototypeViews.isEmpty {
      try container.encode(prototypeViews, forKey: .prototypeViews)
    }
    try container.encodeIfPresent(graphql, forKey: .graphql)
    let settings = buildSettings.normalized()
    if !settings.isEmpty {
      try container.encode(settings, forKey: .buildSettings)
    }
    if !packages.isEmpty {
      try container.encode(packages, forKey: .packages)
    }
    if !libraries.isEmpty {
      try container.encode(libraries, forKey: .libraries)
    }
    if !icons.isEmpty {
      try container.encode(icons, forKey: .icons)
    }
    if !generatesResources {
      try container.encode(false, forKey: .generatesResources)
    }
    if product != .application {
      try container.encode(product, forKey: .product)
    }
  }

  private enum CodingKeys: String, CodingKey {
    case version, sdk, appInfo, menus, windows, bindings, actions, prototypeViews, graphql, buildSettings, packages, libraries, icons, generatesResources, product
    case legacyViews = "views"
  }

  public static var empty: BeigeProject {
    BeigeProject(
      menus: [
        .appleMenu(),
        MenuDefinition(
          title: "File",
          menuType: .standard,
          items: [
            MenuItem(title: "Quit", shortcut: "Q", actionId: "quit")
          ]
        ),
      ],
      windows: [
        .defaultWindow()
      ]
    )
  }
}

/// What a project builds: an application, or something the Mac loads from
/// its System Folder. Run launches an application; the others it installs.
public enum ProductKind: String, Codable, CaseIterable, Equatable, Sendable {
  case application
  /// A system extension (INIT), in the Extensions folder. One with no
  /// startup code is just resources that apps share, like Classic Emoji.
  case systemExtension
  /// A control panel (cdev), in the Control Panels folder.
  case controlPanel

  public var title: String {
    switch self {
    case .application: "Application"
    case .systemExtension: "System Extension"
    case .controlPanel: "Control Panel"
    }
  }

  /// The Finder file type of what it builds.
  public var fileType: String {
    switch self {
    case .application: "APPL"
    case .systemExtension: "INIT"
    case .controlPanel: "cdev"
    }
  }

  /// The System Folder folder it goes in, or nil for an application.
  public var systemFolder: String? {
    switch self {
    case .application: nil
    case .systemExtension: "Extensions"
    case .controlPanel: "Control Panels"
    }
  }
}
