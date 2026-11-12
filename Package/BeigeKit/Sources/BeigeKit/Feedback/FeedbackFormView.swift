// Ported from Merrimo's Package/FeedbackKit (FeedbackFormView.swift), macOS only, with the
// owner's Status picker from StoryForgeKit's copy and an email field in place of an account.

import AppKit
import BeigeBrand
import ComposableArchitecture
import DesignSystem
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

/// Help ▸ Send Feedback…: the form, in its own window ("Send Feedback", which Capture Window
/// leaves out when it picks the window to capture).
public struct FeedbackFormView: View {
  @Bindable var store: StoreOf<FeedbackFeature>
  @Environment(\.design) var ds
  @Environment(\.dismiss) private var dismiss
  @State private var isDropTargeted = false

  public init(store: StoreOf<FeedbackFeature>) {
    self.store = store
  }

  private var limit: Int { FeedbackRequest.maxScreenshots }

  public var body: some View {
    NavigationStack {
      Form {
        typeSection
        titleSection
        descriptionSection
        attachmentsSection
        notificationSection
        if store.canTriage {
          triageSection
        }
      }
      .navigationTitle("Send Feedback")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            store.send(.dismiss)
            dismiss()
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Send") {
            store.send(.submit)
            dismiss()
          }
          .disabled(store.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .padding(ds.spacing.md)
    .frame(minWidth: 460, minHeight: 380)
    .onAppear {
      if !store.isPresented { store.send(.show) }
    }
    // Closing with the close button skips Cancel and Send: mark the form closed, so the next
    // open starts blank instead of keeping the draft.
    .onDisappear { store.send(.dismiss) }
  }

  // MARK: - Sections

  private var typeSection: some View {
    Section {
      Picker(selection: $store.feedbackType) {
        ForEach(FeedbackType.allCases, id: \.self) { type in
          Label(type.rawValue, systemImage: type.icon).tag(type)
        }
      } label: {
        Text("Type")
      }
      .labelsHidden()
    }
  }

  private var titleSection: some View {
    Section {
      TextField(text: $store.title, prompt: Text(titlePlaceholder)) { Text("Summary") }
        .labelsHidden()
    } header: {
      Text("Summary")
    }
  }

  private var descriptionSection: some View {
    Section {
      TextEditor(text: $store.description)
        .frame(minHeight: 100)
        .font(ds.typography.body)
    } header: {
      Text("Details")
    } footer: {
      Text(descriptionFooter)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
    }
  }

  private var attachmentsSection: some View {
    Section {
      HStack(spacing: ds.spacing.sm) {
        Button {
          captureMainWindow()
        } label: {
          Label("Capture Window", systemImage: "camera.viewfinder")
        }
        Button {
          pickFilesFromDisk()
        } label: {
          Label("Add Files…", systemImage: "folder")
        }
      }
      .disabled(store.attachedImages.count >= limit)
      dropZone

      if !store.attachedImages.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: ds.spacing.sm) {
            ForEach(store.attachedImages) { image in
              attachmentThumbnail(image)
            }
          }
          .padding(.vertical, ds.spacing.xs)
        }
      }
    } header: {
      Text("Screenshots")
    } footer: {
      Text("Capture a \(AppBrand.name) window, drag images in, or browse. Up to \(limit) images.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
    }
  }

  private var dropZone: some View {
    RoundedRectangle(cornerRadius: ds.radius.md)
      .strokeBorder(
        isDropTargeted ? ds.colors.accent : ds.colors.separator,
        style: StrokeStyle(lineWidth: 2, dash: [6])
      )
      .background(
        RoundedRectangle(cornerRadius: ds.radius.md)
          .fill(isDropTargeted ? ds.colors.accent.opacity(0.08) : ds.colors.surface.opacity(0.5))
      )
      .frame(height: 60)
      .overlay {
        Label("Drop images here", systemImage: "arrow.down.doc")
          .font(ds.typography.subheadline)
          .foregroundStyle(ds.colors.textTertiary)
      }
      .onDrop(of: [UTType.image], isTargeted: $isDropTargeted) { providers in
        handleDrop(providers)
      }
  }

  private var notificationSection: some View {
    Section {
      Toggle(isOn: $store.wantsNotification) {
        Label {
          Text("Let me know when it’s fixed")
            .font(ds.typography.subheadline)
        } icon: {
          Image(systemName: "bell.fill")
            .foregroundStyle(ds.colors.info)
        }
      }
      if store.wantsNotification {
        TextField(text: $store.email, prompt: Text("you@example.com")) { Text("Email") }
          .textContentType(.emailAddress)
      }
    } footer: {
      if store.wantsNotification {
        Text("Only used to tell you about this report.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
      }
    }
  }

  /// Only on the owner's Mac: file with a Status other than New, so triage leaves it for now.
  private var triageSection: some View {
    Section {
      // Label hidden like the Type picker's: a visible one sits in the form's label column and
      // insets every row.
      Picker("Status", selection: $store.notionStatus) {
        ForEach(FeedbackStatus.allCases, id: \.self) { status in
          Text(status.rawValue).tag(status)
        }
      }
      .labelsHidden()
    } header: {
      Text("Triage")
    } footer: {
      Text("Any Status other than New keeps triage from picking this up.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
    }
  }

  // MARK: - Attachments

  private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
    guard store.attachedImages.count < limit else { return false }
    for provider in providers.prefix(limit - store.attachedImages.count) {
      provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
        guard let data else { return }
        let id = UUID()
        let image = FeedbackFeature.AttachedImage(id: id, data: data, filename: "screenshot-\(id.uuidString.prefix(8)).png")
        Task { @MainActor in store.send(.addAttachedImage(image)) }
      }
    }
    return true
  }

  private func captureMainWindow() {
    guard store.attachedImages.count < limit,
      let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.title != "Send Feedback" })
    else { return }
    let windowID = CGWindowID(window.windowNumber)
    Task { @MainActor in
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else { return }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * window.backingScaleFactor)
        config.height = Int(window.frame.height * window.backingScaleFactor)
        config.captureResolution = .best
        config.showsCursor = false
        let cgImage = try await SCScreenshotManager.captureImage(
          contentFilter: SCContentFilter(desktopIndependentWindow: scWindow), configuration: config)
        guard let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else { return }
        let id = UUID()
        store.send(.addAttachedImage(.init(id: id, data: png, filename: "window-capture-\(id.uuidString.prefix(8)).png")))
      } catch {
        // Screen capture fails without the Screen Recording permission.
      }
    }
  }

  private func pickFilesFromDisk() {
    guard store.attachedImages.count < limit else { return }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.image]
    panel.begin { response in
      guard response == .OK else { return }
      for url in panel.urls.prefix(limit - store.attachedImages.count) {
        guard let data = try? Data(contentsOf: url) else { continue }
        let id = UUID()
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
        store.send(.addAttachedImage(.init(id: id, data: data, filename: "file-\(id.uuidString.prefix(8)).\(ext)")))
      }
    }
  }

  private func attachmentThumbnail(_ image: FeedbackFeature.AttachedImage) -> some View {
    ZStack(alignment: .topTrailing) {
      if let nsImage = NSImage(data: image.data) {
        Image(nsImage: nsImage)
          .resizable()
          .aspectRatio(contentMode: .fill)
          .frame(width: 80, height: 80)
          .clipShape(RoundedRectangle(cornerRadius: ds.radius.sm))
      }
      Button {
        store.send(.removeAttachment(image.id))
      } label: {
        Image(systemName: "xmark.circle.fill")
          .font(.system(size: 18))
          .foregroundStyle(.white, .black.opacity(0.6))
      }
      .buttonStyle(.plain)
      .offset(x: 4, y: -4)
    }
  }

  // MARK: - Helpers

  private var titlePlaceholder: String {
    switch store.feedbackType {
    case .bug: "What went wrong?"
    case .featureRequest: "What would you like to see?"
    case .suggestion: "What could be improved?"
    case .question: "What do you need help with?"
    case .polish: "What feels rough or unfinished?"
    case .performance: "What feels slow?"
    case .other: "What's on your mind?"
    }
  }

  private var descriptionFooter: String {
    switch store.feedbackType {
    case .bug: "Describe what you expected to happen vs what actually happened."
    case .featureRequest: "Describe the feature and how you'd use it."
    case .suggestion: "Any additional context or examples."
    case .question: "Provide any relevant context."
    case .polish: "Describe the detail that feels off and how it could look or feel better."
    case .performance: "Describe what you were doing, what was slow, and roughly how long it took."
    case .other: "Any details that help us understand."
    }
  }
}

#Preview("Send Feedback") {
  FeedbackFormView(store: Store(initialState: FeedbackFeature.State()) { FeedbackFeature() })
}

#Preview("Send Feedback · owner") {
  var state = FeedbackFeature.State()
  state.isPresented = true
  state.canTriage = true
  state.wantsNotification = true
  state.title = "The Run button stays grey"
  return FeedbackFormView(store: Store(initialState: state) { FeedbackFeature() })
}
