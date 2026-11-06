import BeigeModels
import DesignSystem
import SwiftUI

/// Dialog for creating a new Classic Mac project from a template.
///
/// Collects a project name and creator code, then uses `NSSavePanel`
/// to let the user choose where to create the project directory.
public struct NewProjectView: View {
  @Environment(\.design) private var ds
  @Environment(\.dismiss) private var dismiss

  @State private var projectName = ""
  @State private var creatorCode = ""
  @State private var autoCreatorCode = true
  @State private var errorMessage: String?
  @State private var isCreating = false

  /// Called after the project is successfully created, with the `.beige` file URL.
  private let onCreated: (URL) -> Void

  public init(onCreated: @escaping (URL) -> Void) {
    self.onCreated = onCreated
  }

  public var body: some View {
    VStack(spacing: 0) {
      // Header
      VStack(spacing: ds.spacing.xs) {
        Image(systemName: "hammer.fill")
          .font(.system(size: 32))
          .foregroundStyle(ds.colors.accent)
        Text("New Classic Mac Project")
          .font(ds.typography.title2)
      }
      .padding(.top, ds.spacing.lg)
      .padding(.bottom, ds.spacing.md)

      // Form
      Form {
        TextField("Project Name", text: $projectName)
          .onChange(of: projectName) { _, newValue in
            if autoCreatorCode {
              creatorCode = ProjectTemplateGenerator.creatorCode(from: newValue)
            }
          }

        HStack {
          TextField("Creator Code", text: Binding(
            get: { creatorCode },
            set: { creatorCode = $0; autoCreatorCode = false }
          ))
          .frame(maxWidth: 80)
          Text("4-character code")
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textTertiary)
        }
      }
      .formStyle(.grouped)
      .scrollDisabled(true)

      if let errorMessage {
        Text(errorMessage)
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.error)
          .padding(.horizontal, ds.spacing.lg)
      }

      Spacer()

      // Buttons
      HStack {
        Spacer()
        Button("Cancel") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button("Create...") {
          createProject()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!isValid)
      }
      .padding(ds.spacing.lg)
    }
    .frame(width: 400, height: 280)
  }

  private var isValid: Bool {
    ProjectTemplateGenerator.validationError(projectName: projectName, creatorCode: creatorCode) == nil
      && !isCreating
  }

  private func createProject() {
    errorMessage = nil

    let panel = NSSavePanel()
    panel.title = "Choose Project Location"
    panel.nameFieldLabel = "Project Folder:"
    panel.nameFieldStringValue = projectName
    panel.canCreateDirectories = true
    panel.showsTagField = false

    // Default to Classic/Apps/ if we can find it
    if let classicApps = findClassicAppsDirectory() {
      panel.directoryURL = classicApps
    }

    panel.begin { response in
      guard response == .OK, let url = panel.url else { return }
      isCreating = true

      do {
        let beigeURL = try ProjectTemplateGenerator.generate(
          projectName: projectName,
          creatorCode: creatorCode,
          outputDirectory: url
        )
        dismiss()
        onCreated(beigeURL)
      } catch {
        errorMessage = error.localizedDescription
        isCreating = false
      }
    }
  }

  /// Attempts to find the `Classic/Apps/` directory by checking common locations.
  private func findClassicAppsDirectory() -> URL? {
    // Check UserDefaults for last used directory
    if let saved = UserDefaults.standard.url(forKey: "lastNewProjectDirectory") {
      return saved
    }

    // Walk up from the app bundle to find Classic/Apps/
    var dir = Bundle.main.bundleURL
    for _ in 0..<15 {
      dir = dir.deletingLastPathComponent()
      let candidate = dir.appendingPathComponent("Classic/Apps")
      if FileManager.default.isDirectory(at: candidate) {
        return candidate
      }
    }

    return nil
  }
}

extension FileManager {
  fileprivate func isDirectory(at url: URL) -> Bool {
    var isDir: ObjCBool = false
    return fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
  }
}
