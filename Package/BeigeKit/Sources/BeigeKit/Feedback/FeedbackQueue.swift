// Ported from Merrimo's Package/FeedbackKit (FeedbackQueue.swift): reports that couldn't be
// sent wait on disk, screenshots and all, and go again at the next launch.

import BeigeBrand
import ComposableArchitecture
import Foundation

/// A report waiting to be sent.
public struct PendingFeedback: Codable, Equatable, Sendable {
  public var id: String
  public var report: FeedbackReport
  public var createdAt: Date

  public init(id: String, report: FeedbackReport, createdAt: Date) {
    self.id = id
    self.report = report
    self.createdAt = createdAt
  }
}

public struct FeedbackQueue: Sendable {
  public var save: @Sendable (PendingFeedback) throws -> Void
  public var loadAll: @Sendable () -> [PendingFeedback]
  public var remove: @Sendable (String) -> Void

  public init(
    save: @escaping @Sendable (PendingFeedback) throws -> Void,
    loadAll: @escaping @Sendable () -> [PendingFeedback],
    remove: @escaping @Sendable (String) -> Void
  ) {
    self.save = save
    self.loadAll = loadAll
    self.remove = remove
  }
}

extension FeedbackQueue: DependencyKey {
  /// ~/Library/Application Support/Code Beige/PendingFeedback
  static var directory: URL { AppFolders.support.appending(path: "PendingFeedback") }

  public static var liveValue: Self {
    let directory = Self.directory
    return .init(
      save: { pending in
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(pending).write(to: directory.appending(path: "\(pending.id).json"), options: .atomic)
      },
      loadAll: {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
          .compactMap { try? JSONDecoder().decode(PendingFeedback.self, from: Data(contentsOf: $0)) }
          .sorted { $0.createdAt < $1.createdAt }
      },
      remove: { id in
        try? FileManager.default.removeItem(at: directory.appending(path: "\(id).json"))
      }
    )
  }

  public static var testValue: Self {
    .init(save: { _ in }, loadAll: { [] }, remove: { _ in })
  }
}

extension DependencyValues {
  public var feedbackQueue: FeedbackQueue {
    get { self[FeedbackQueue.self] }
    set { self[FeedbackQueue.self] = newValue }
  }
}
