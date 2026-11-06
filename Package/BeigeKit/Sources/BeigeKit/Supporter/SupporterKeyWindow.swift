import SwiftUI

/// The Supporter Key window (Code Beige › Enter Supporter Key…): paste a key, or, with one
/// entered, the badge and a way to remove it.
public struct SupporterKeyWindow: View {
  @Bindable var model: SupporterKeyModel

  public init(model: SupporterKeyModel) { self.model = model }

  public var body: some View {
    Group {
      if let key = model.supporter.key {
        SupporterKeyThanksView(key: key, remove: model.remove)
      } else {
        SupporterKeyEntryView(model: model)
      }
    }
    .padding(20)
    .frame(width: 420)
  }
}

struct SupporterKeyEntryView: View {
  @Bindable var model: SupporterKeyModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Paste your supporter key")
        .font(.system(size: 15, weight: .semibold))
      Text("It's on the thank-you page and in the email from your purchase. One key works on all your Macs.")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      TextEditor(text: $model.text)
        .font(.system(size: 11, design: .monospaced))
        .scrollContentBackground(.hidden)
        .padding(6)
        .frame(height: 84)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
        .overlay(
          RoundedRectangle(cornerRadius: 7)
            .strokeBorder(model.error == nil ? Color.primary.opacity(0.1) : .red, lineWidth: model.error == nil ? 1 : 1.5)
        )
        .accessibilityLabel("Supporter key")
      if let error = model.error {
        Label(error.message, systemImage: "exclamationmark.circle")
          .font(.system(size: 12))
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        SupportLink("Get a key…")
        Spacer()
        Button("Cancel") { dismiss() }
          .keyboardShortcut(.cancelAction)
        Button("Enter Key") { model.submit() }
          .keyboardShortcut(.defaultAction)
          .disabled(model.isEmpty)
      }
    }
  }
}

struct SupporterKeyThanksView: View {
  let key: SupporterKey
  let remove: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var confirmingRemoval = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SupporterBadge(key: key)
      Text(
        "Thank you! Your key unlocks the app icons, the CRT looks and this badge. Enter it on each Mac you use: it's checked right here, never online."
      )
      .font(.system(size: 12))
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Remove Key…") { confirmingRemoval = true }
          .buttonStyle(.link)
          .foregroundStyle(.red)
        Spacer()
        Button("Done") { dismiss() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .alert("Remove your supporter key from this Mac?", isPresented: $confirmingRemoval) {
      Button("Remove", role: .destructive, action: remove)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The extras turn off here until you enter it again. It keeps working on your other Macs.")
    }
  }
}

#Preview("Entry") {
  SupporterKeyWindow(model: SupporterKeyModel(supporter: Supporter(unlocksEverything: false)))
}

#Preview("Thanks") {
  SupporterKeyThanksView(
    key: SupporterKey(token: "", name: "Tozer Test", issued: "2026-11-06", purchase: ""), remove: {}
  )
  .padding(20)
  .frame(width: 420)
}
