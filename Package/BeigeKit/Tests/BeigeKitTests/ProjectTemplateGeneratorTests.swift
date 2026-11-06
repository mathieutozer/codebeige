import BeigeKit
import BeigeModels
import CppGeneration
import Foundation
import Testing

struct ProjectTemplateGeneratorTests {
  @Test func namesBecomePascalCaseWithoutChangingExistingAcronyms() {
    #expect(ProjectTemplateGenerator.buildIdentifier(for: "New One") == "NewOne")
    #expect(ProjectTemplateGenerator.buildIdentifier(for: "my-game") == "MyGame")
    #expect(ProjectTemplateGenerator.buildIdentifier(for: "SDKSmoke") == "SDKSmoke")
    #expect(ProjectTemplateGenerator.buildIdentifier(for: "123 App") == "App123App")
    #expect(ProjectTemplateGenerator.buildIdentifier(for: "日本語") == "App")
  }

  @Test func displayNamesRemainIntactWhileBuildIdentifiersArePortable() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["New One", "123 App", "My-game", "clean", "日本語", "A \"quoted\" app"] {
      let directory = root.appendingPathComponent(name)
      let code = ProjectTemplateGenerator.creatorCode(from: name)
      let url = try ProjectTemplateGenerator.generate(projectName: name, creatorCode: code, outputDirectory: directory)
      let document = try JSONDecoder().decode(BeigeProject.self, from: Data(contentsOf: url))
      #expect(url.lastPathComponent == name + ".beige")
      #expect(document.appInfo.name == name)
      #expect(document.appInfo.creator == code)
      #expect(document.windows.first?.title == name)
      #expect(code.utf8.count == 4 && code.utf8.allSatisfy { (65...90).contains($0) })
      let identifier = ProjectTemplateGenerator.buildIdentifier(for: name)
      #expect(identifier.range(of: "^[A-Za-z][A-Za-z0-9_]*$", options: .regularExpression) != nil)
      let cmake = try String(contentsOf: directory.appendingPathComponent("CMakeLists.txt"), encoding: .utf8)
      #expect(cmake.contains("project(\(identifier) LANGUAGES C CXX)"))
      let preview = try String(contentsOf: directory.appendingPathComponent("preview_main.cpp"), encoding: .utf8)
      #expect(preview.contains("struct \(identifier)PreviewApp : PreviewApp"))
    }
  }

  @Test func newProjectsArePinned() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = try ProjectTemplateGenerator.generate(
      projectName: "Pinned", creatorCode: "PINN", outputDirectory: directory, sdkVersion: "0.2.0")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    #expect(json?["sdk"] as? String == "0.2.0")
  }

  @Test func bindingTypesUseTheSamePascalCaseName() {
    let project = ProjectTemplateGenerator.templateProject(name: "New One", creatorCode: "NEWO")
    let source = CppCodeGenerator.generate(from: project)
    #expect(source.contains("TCA::Store<NewOneState, NewOneAction>"))
    #expect(!source.contains("New OneState"))
  }

  @Test func displayTextIsEscapedAndCannotReplaceTemplateTokens() {
    let main = ProjectTemplateGenerator.mainCppContent(projectName: "A \"quoted\" \\ {{BUILD_IDENTIFIER}} app")
    #expect(main.contains(#"if (info.title.empty()) info.title = "A \"quoted\" \\ {{BUILD_IDENTIFIER}} app";"#))
    let cmake = ProjectTemplateGenerator.cmakeListsContent(projectName: "Literal ${HOME} ]=] name", creatorCode: "TEST")
    #expect(cmake.contains("set(CODE_BEIGE_DOCUMENT [==[Literal ${HOME} ]=] name.beige]==])"))
  }

  @Test func invalidInputsFailBeforeCreatingFiles() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    for name in ["", " ", "../escape", "a/b", "a:b", "line\nname"] {
      #expect(throws: (any Error).self) {
        try ProjectTemplateGenerator.generate(projectName: name, creatorCode: "TEST", outputDirectory: directory)
      }
      #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
    #expect(ProjectTemplateGenerator.validationError(projectName: "Valid", creatorCode: "日本語語") != nil)
  }
}
