import BeigeEnvironment
import BeigeModels
import Foundation
import RezGeneration

/// Generates a complete Classic Mac project from a template.
///
/// Creates a project directory containing `CMakeLists.txt`, `main.cpp`,
/// `preview_main.cpp` and a `.beige` document,
/// all ready to build and preview with the Retro68 toolchain.
public enum ProjectTemplateGenerator {
  /// Generates all template files into the output directory.
  ///
  /// - Parameters:
  ///   - projectName: The name of the project (e.g., "TextFieldTest").
  ///   - creatorCode: A 4-character Mac creator code (e.g., "TFLD").
  ///   - outputDirectory: The directory to write files into (created if needed).
  ///   - sdkVersion: The Classic SDK version the project is pinned to: by default the
  ///     installed SDK's, none when Code Beige isn't set up.
  /// - Returns: The URL of the generated `.beige` file.
  public static func generate(
    projectName: String,
    creatorCode: String,
    outputDirectory: URL,
    sdkVersion: String? = SDKResolver.defaultVersion()?.description
  ) throws -> URL {
    if let error = validationError(projectName: projectName, creatorCode: creatorCode) {
      throw TemplateError.invalidInput(error)
    }
    let fm = FileManager.default
    try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

    // CMakeLists.txt
    let cmake = cmakeListsContent(projectName: projectName, creatorCode: creatorCode)
    try cmake.write(
      to: outputDirectory.appendingPathComponent("CMakeLists.txt"),
      atomically: true,
      encoding: .utf8
    )

    // main.cpp
    let main = mainCppContent(projectName: projectName)
    try main.write(
      to: outputDirectory.appendingPathComponent("main.cpp"),
      atomically: true,
      encoding: .utf8
    )

    // preview_main.cpp
    let preview = previewMainCppContent(projectName: projectName)
    try preview.write(
      to: outputDirectory.appendingPathComponent("preview_main.cpp"),
      atomically: true,
      encoding: .utf8
    )

    // {ProjectName}.beige
    var project = templateProject(name: projectName, creatorCode: creatorCode)
    project.sdk = sdkVersion
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(project)
    let beigeURL = outputDirectory.appendingPathComponent(DocumentFile.name(projectName))
    try data.write(to: beigeURL)

    // Generated/ResourceData.cpp (embeds CUIv/CUIw binary resources for preview)
    let generatedDir = outputDirectory.appendingPathComponent("Generated")
    try fm.createDirectory(at: generatedDir, withIntermediateDirectories: true)
    let resourceData = ResourceDataGenerator.generate(from: project)
    try resourceData.write(
      to: generatedDir.appendingPathComponent("ResourceData.cpp"),
      atomically: true,
      encoding: .utf8
    )

    return beigeURL
  }

  /// Creates a template `BeigeProject` with standard menus and one window.
  public static func templateProject(
    name: String,
    creatorCode: String
  ) -> BeigeProject {
    BeigeProject(
      appInfo: AppInfo(name: name, creator: creatorCode),
      menus: [
        .appleMenu(aboutTitle: "About \(name)..."),
        MenuDefinition(
          id: "fileMenu",
          title: "File",
          menuType: .standard,
          items: [
            MenuItem(id: "new", title: "New", shortcut: "N", actionId: "newDocument"),
            MenuItem(id: "open", title: "Open...", shortcut: "O", actionId: "openDocument"),
            .separator(),
            MenuItem(id: "quit", title: "Quit", shortcut: "Q", actionId: "quit"),
          ]
        ),
        MenuDefinition(
          id: "editMenu",
          title: "Edit",
          menuType: .standard,
          items: [
            MenuItem(id: "undo", title: "Undo", shortcut: "Z", actionId: "undo"),
            .separator(),
            MenuItem(id: "cut", title: "Cut", shortcut: "X", actionId: "cut"),
            MenuItem(id: "copy", title: "Copy", shortcut: "C", actionId: "copy"),
            MenuItem(id: "paste", title: "Paste", shortcut: "V", actionId: "paste"),
            MenuItem(id: "clear", title: "Clear", actionId: "clear"),
          ]
        ),
      ],
      windows: [
        WindowDefinition(
          id: "mainWindow",
          title: name,
          width: 400,
          height: 300,
          views: [
            ViewDefinition(
              id: "root",
              type: .vStack,
              name: "Root",
              layout: YogaLayout(
                flexGrow: 1,
                paddingTop: .points(8),
                paddingBottom: .points(8),
                paddingLeft: .points(8),
                paddingRight: .points(8)
              ),
              properties: ViewProperties(spacing: 8),
              children: [
                ViewDefinition(
                  id: "titleLabel",
                  type: .text,
                  name: "Title",
                  layout: YogaLayout(alignSelf: .center),
                  properties: ViewProperties(title: name, bold: true, fontSize: 20)
                )
              ]
            )
          ]
        )
      ]
    )
  }

  /// Generates a 4-character Mac creator code from a project name.
  public static func creatorCode(from name: String) -> String {
    let upper = name.uppercased().filter { $0.isASCII && $0.isLetter }
    let consonants = upper.filter { !"AEIOU".contains($0) }
    let source = consonants.isEmpty ? upper : consonants
    var code = String(source.prefix(4))
    // Pad with characters from the full name if too short
    if code.count < 4 {
      let remaining = upper.filter { !code.contains($0) }
      for ch in remaining where code.count < 4 {
        code.append(ch)
      }
    }
    // Pad with X if still too short
    while code.count < 4 {
      code.append("X")
    }
    return code
  }

  /// Keep the user's display name separate from PascalCase build/C++ identifiers.
  /// Preserve existing acronym casing and prefix names that would start with a digit.
  public static func buildIdentifier(for name: String) -> String {
    SourceIdentifier.pascalCase(name)
  }

  /// Shared by the form and generator so invalid input fails before writing files.
  public static func validationError(projectName: String, creatorCode: String) -> String? {
    if projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return "Enter a project name."
    }
    if projectName == "." || projectName == ".."
      || projectName.contains("/") || projectName.contains(":")
      || projectName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
      return "Project names cannot contain path separators or control characters."
    }
    if creatorCode.utf8.count != 4 || !creatorCode.utf8.allSatisfy({ (32...126).contains($0) }) {
      return "The creator code must be exactly four printable ASCII characters."
    }
    return nil
  }

  public enum TemplateError: LocalizedError {
    case invalidInput(String)
    public var errorDescription: String? {
      switch self { case .invalidInput(let message): message }
    }
  }

  // MARK: - Template Content

  /// Bracket arguments preserve literal filenames, including quotes, dollars and
  /// backslashes. Choose a delimiter that cannot be closed by the supplied value.
  private static func cmakeLiteral(_ value: String) -> String {
    var delimiter = "="
    while value.contains("]" + delimiter + "]") { delimiter += "=" }
    return "[" + delimiter + "[" + value + "]" + delimiter + "]"
  }

  private static func cppString(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: "\r", with: "\\r")
      .replacingOccurrences(of: "\t", with: "\\t")
  }

  public static func cmakeListsContent(projectName: String, creatorCode: String) -> String {
    cmakeTemplate
      .replacingOccurrences(of: "{{BUILD_IDENTIFIER}}", with: buildIdentifier(for: projectName))
      .replacingOccurrences(of: "{{CREATOR_CODE}}", with: cmakeLiteral(creatorCode))
      .replacingOccurrences(of: "{{DOCUMENT_FILENAME}}", with: cmakeLiteral(DocumentFile.name(projectName)))
  }

  public static func mainCppContent(projectName: String) -> String {
    mainCppTemplate
      .replacingOccurrences(of: "{{BUILD_IDENTIFIER}}", with: buildIdentifier(for: projectName))
      .replacingOccurrences(of: "{{DISPLAY_NAME}}", with: cppString(projectName))
  }

  public static func previewMainCppContent(projectName: String) -> String {
    previewMainCppTemplate
      .replacingOccurrences(of: "{{BUILD_IDENTIFIER}}", with: buildIdentifier(for: projectName))
  }

}

// MARK: - Template Strings

extension ProjectTemplateGenerator {
  // swiftlint:disable line_length

  private static let cmakeTemplate = """
    cmake_minimum_required(VERSION 3.20)
    project({{BUILD_IDENTIFIER}} LANGUAGES C CXX)
    set(CODE_BEIGE_DOCUMENT {{DOCUMENT_FILENAME}})

    set(CLASSIC_SDK_ROOT "" CACHE PATH "Managed SDK or local SDK checkout")
    option(CLASSIC_SDK_NATIVE "Build the macOS live preview" OFF)
    option(CLASSIC_SDK_MULTIVERSAL "Use open Toolbox interfaces" ON)
    if(NOT EXISTS "${CLASSIC_SDK_ROOT}/cmake/ClassicApplications.cmake")
      message(FATAL_ERROR "Set CLASSIC_SDK_ROOT to your Classic SDK checkout or installation")
    endif()
    add_subdirectory("${CLASSIC_SDK_ROOT}" "${CMAKE_CURRENT_BINARY_DIR}/classic-sdk")

    # GraphQL codegen writes Generated/*.generated.cpp. Only an app that uses
    # them links the GraphQL client and networking: Open Transport can hang
    # apps that link it without using it.
    file(GLOB CODE_BEIGE_GRAPHQL_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/Generated/*.generated.cpp")
    if(CODE_BEIGE_GRAPHQL_SOURCES AND NOT TARGET ClassicSDK::GraphQL)
      message(FATAL_ERROR "This app uses GraphQL, which needs the networking-enabled SDK. Rerun Workspace Setup to update it.")
    endif()

    if(CLASSIC_SDK_NATIVE)
      classic_sdk_add_preview(classicpreview
        SOURCES preview_main.cpp Generated/ResourceData.cpp ${CODE_BEIGE_GRAPHQL_SOURCES})
      if(CODE_BEIGE_GRAPHQL_SOURCES)
        target_link_libraries(classicpreview PRIVATE ClassicSDK::GraphQL)
        target_include_directories(classicpreview PRIVATE Generated)
      endif()
    else()
      classic_sdk_add_application({{BUILD_IDENTIFIER}}
        CREATOR {{CREATOR_CODE}}
        DOCUMENT "${CMAKE_CURRENT_SOURCE_DIR}/${CODE_BEIGE_DOCUMENT}"
        SOURCES main.cpp ${CODE_BEIGE_GRAPHQL_SOURCES})
      if(CODE_BEIGE_GRAPHQL_SOURCES)
        target_link_libraries({{BUILD_IDENTIFIER}} PRIVATE ClassicSDK::GraphQL ClassicSDK::Networking)
        target_include_directories({{BUILD_IDENTIFIER}} PRIVATE Generated)
      endif()
    endif()
    """

  private static let mainCppTemplate = """
    /*
     * {{BUILD_IDENTIFIER}} - Classic Mac application
     *
     * This app loads its menu bar from MBAR/MENU resources and its window
     * content from CUIv resources, all generated from a .beige document
     * by the classicui2rez converter at build time.
     */

    #include "ClassicUI.h"
    #include "ResourceView.h"
    #include "SerialDebug.h"

    #include <Memory.h>
    #include <Quickdraw.h>
    #include <Fonts.h>
    #include <Windows.h>
    #include <Menus.h>
    #include <TextEdit.h>
    #include <Dialogs.h>
    #include <Events.h>
    #include <Resources.h>
    #include <ToolUtils.h>
    #include <Sound.h>

    using namespace ClassicUI;

    // Resource IDs matching the generated .r file
    enum {
        kMBarID = 128,
        kMenuActionsID = 128,
        kMainWindowCUIv = 128
    };

    int main() {
        DEBUG_LOG("{{BUILD_IDENTIFIER}}: main() enter");

        // Grow the heap to the whole partition before anything allocates;
        // Retro68's allocator doesn't grow it on demand.
        MaxApplZone();

        // Initialize Mac Toolbox
        InitGraf(&qd.thePort);
        InitFonts();
        InitWindows();
        InitMenus();
        TEInit();
        InitDialogs(nullptr);
        InitCursor();
        DEBUG_LOG("{{BUILD_IDENTIFIER}}: toolbox init done");

        // Load menus and connect action IDs from the .beige document.
        // Both File > Quit and Command-Q dispatch through this binding.
        bool quitRequested = false;
        auto menuBar = MenuBarFromResource(kMBarID, kMenuActionsID, {
            {"quit", [&]() { quitRequested = true; }}
        });
        DEBUG_LOG("{{BUILD_IDENTIFIER}}: menu bar loaded");

        // Load window content from CUIv resource
        ViewPtr content = LoadViewFromResource(kMainWindowCUIv);
        DEBUG_LOG("{{BUILD_IDENTIFIER}}: resource loaded, content=%s", content ? "ok" : "null");
        if (!content) {
            // Fallback: show a simple text label if resource loading fails
            content = Text("CUIv resource not found");
        }

        // Create and show the window using ClassicUI framework
        DEBUG_LOG("{{BUILD_IDENTIFIER}}: creating window");
        // Open the window at the title and size the document gives it (CUIw).
        WindowInfo info = LoadWindowInfoFromResource(kMainWindowCUIv);
        if (info.title.empty()) info.title = "{{DISPLAY_NAME}}";
        ClassicWindow window(info.title, info.width, info.height, content);
        DEBUG_LOG("{{BUILD_IDENTIFIER}}: window created, entering event loop");

        // Let the event finish before returning, so window cleanup runs normally.
        while (!quitRequested && window.processEvent()) {}
        setMenuBar(nullptr);

        return 0;
    }
    """

  private static let previewMainCppTemplate = """
    /*
     * preview_main.cpp - {{BUILD_IDENTIFIER}} preview entry point
     *
     * Implements createPreviewApp()/destroyPreviewApp() for live preview.
     * Loads UI from CUIv resources generated by \(AppBrand.name).
     * Linked into libclassicpreview.dylib when PREVIEW_APP_DIR points here.
     */

    #include "PreviewApp.h"
    #include "ClassicUI.h"
    #include "ResourceView.h"

    // Generated resource data (CUIv binary embedded as C++ arrays)
    extern void registerGeneratedResources();

    struct {{BUILD_IDENTIFIER}}PreviewApp : PreviewApp {
      {{BUILD_IDENTIFIER}}PreviewApp() {
        // Register CUIv/CUIw resources from \(AppBrand.name)-generated data
        registerGeneratedResources();

        // Load UI from CUIv resource (same as the real 68k app)
        rootView = LoadViewFromResource(128);
        if (!rootView) {
          rootView = Text("CUIv resource not found");
        }
      }
    };

    PreviewApp* createPreviewApp() {
      return new {{BUILD_IDENTIFIER}}PreviewApp();
    }

    void destroyPreviewApp(PreviewApp* app) {
      delete app;
    }
    """

}
