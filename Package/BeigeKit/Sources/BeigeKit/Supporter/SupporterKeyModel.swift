import Foundation
import Observation

/// What the Supporter Key window is showing: the text being entered and why it was refused,
/// over the app's `Supporter`. A `codebeige://supporter` link fills it in too, so a link that
/// doesn't check out still shows what arrived and why.
@MainActor
@Observable
public final class SupporterKeyModel {
  public static let shared = SupporterKeyModel(supporter: .shared)

  public let supporter: Supporter
  /// The key as typed or pasted. Changing it clears the last refusal.
  public var text = "" {
    didSet { if text != oldValue { error = nil } }
  }
  /// Why the last key was refused.
  public private(set) var error: SupporterKeyError?

  public init(supporter: Supporter) {
    self.supporter = supporter
  }

  /// A link arrived before the window could be opened (the app was still launching).
  private var presentationRequested = false

  public func requestPresentation() { presentationRequested = true }

  /// Whether a link is waiting to be shown; asking clears it.
  public func takePresentationRequest() -> Bool {
    defer { presentationRequested = false }
    return presentationRequested
  }

  public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// Enters the text as a key (or the key in a pasted `codebeige://supporter` link).
  @discardableResult
  public func submit() -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let candidate = URL(string: trimmed).flatMap(SupporterLink.key(from:)) ?? trimmed
    do throws(SupporterKeyError) {
      try supporter.enter(candidate)
      text = ""
      error = nil
      return true
    } catch {
      self.error = error
      return false
    }
  }

  /// A key that arrived in a link.
  public func receive(link token: String) {
    text = token
    submit()
  }

  public func remove() {
    supporter.remove()
    text = ""
    error = nil
  }
}
