// Ported from Merrimo's Package/FeedbackKit (FeedbackFeature.swift). Sending closes the form at
// once and the report goes in the background; one that can't go now waits on disk and is
// retried at the next launch. Code Beige has no accounts: an email is asked for only when
// someone wants to hear back, and only the app's owner (FeedbackOwner) sees the Status picker.

import ComposableArchitecture
import Foundation

@Reducer
public struct FeedbackFeature {
  @ObservableState
  public struct State: Equatable {
    public var isPresented = false
    public var title = ""
    public var description = ""
    public var feedbackType: FeedbackType = .bug
    public var attachedImages: [AttachedImage] = []
    public var wantsNotification = false
    /// Kept between reports: it's theirs.
    public var email = ""
    /// The owner's Mac: the Status picker shows.
    public var canTriage = false
    public var notionStatus: FeedbackStatus = .new

    public init() {}
  }

  /// An image to send with the report.
  public struct AttachedImage: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let data: Data
    public let filename: String

    public init(id: UUID, data: Data, filename: String) {
      self.id = id
      self.data = data
      self.filename = filename
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case show
    case dismiss
    case submit
    case removeAttachment(UUID)
    case addAttachedImage(AttachedImage)
    case retryPending
  }

  @Dependency(\.feedbackClient) var feedbackClient
  @Dependency(\.feedbackQueue) var feedbackQueue
  @Dependency(\.feedbackOwner) var feedbackOwner
  @Dependency(\.feedbackDevice) var feedbackDevice
  @Dependency(\.uuid) var uuid
  @Dependency(\.date) var date

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .show:
        // The menu command while the window is up only brings it forward: resetting here
        // would wipe the draft.
        guard !state.isPresented else { return .none }
        state.isPresented = true
        state.title = ""
        state.description = ""
        state.feedbackType = .bug
        state.attachedImages = []
        state.wantsNotification = false
        state.notionStatus = .new
        state.canTriage = feedbackOwner.token() != nil
        return .none

      case .dismiss:
        state.isPresented = false
        return .none

      case .removeAttachment(let id):
        state.attachedImages.removeAll { $0.id == id }
        return .none

      case .addAttachedImage(let image):
        guard state.attachedImages.count < FeedbackRequest.maxScreenshots else { return .none }
        state.attachedImages.append(image)
        return .none

      case .submit:
        let device = feedbackDevice
        let email = state.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let form = FeedbackReport(
          type: state.feedbackType, title: state.title.trimmingCharacters(in: .whitespacesAndNewlines),
          description: state.description, app: device.app, appVersion: device.appVersion, gitSHA: device.gitSHA,
          osVersion: device.osVersion, device: device.device, wantsNotification: state.wantsNotification,
          email: state.wantsNotification && !email.isEmpty ? email : nil,
          status: state.canTriage ? state.notionStatus : nil, screenshots: [])
        let images = state.attachedImages
        let pending = (id: uuid().uuidString, createdAt: date.now)
        // Close at once: the report goes in the background.
        state.isPresented = false
        return .run { [feedbackClient, feedbackQueue] _ in
          var report = form
          report.screenshots = images.compactMap { FeedbackScreenshot.fitting($0.data, filename: $0.filename) }
          do {
            _ = try await feedbackClient.submit(report)
          } catch {
            try? feedbackQueue.save(PendingFeedback(id: pending.id, report: report, createdAt: pending.createdAt))
          }
        }

      case .retryPending:
        return .run { [feedbackClient, feedbackQueue] _ in
          for item in feedbackQueue.loadAll() {
            // Sent, or refused for good: either way it's done with. Still unreachable: it stays.
            if (try? await feedbackClient.submit(item.report)) != nil {
              feedbackQueue.remove(item.id)
            }
          }
        }

      case .binding:
        return .none
      }
    }
  }
}

/// The one feedback form: the Help menu command and the Send Feedback window share it.
@MainActor
public enum FeedbackStore {
  public static let shared = Store(initialState: FeedbackFeature.State()) { FeedbackFeature() }
}
