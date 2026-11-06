import ComposableArchitecture
import BeigeModels
import Foundation
import Omnibox
import SwiftUI
import UniformTypeIdentifiers
import os

extension UTType {
  /// A project document, `Name.beige` (DocumentFile).
  public static var codeBeigeDocument: UTType {
    UTType(exportedAs: "com.tozer.codebeige.document", conformingTo: .json)
  }
}

public final class BeigeDocument: ReferenceFileDocument, ObservableObject {
  public static var readableContentTypes: [UTType] { [.codeBeigeDocument, .json] }

  public let store: StoreOf<BeigeFeature>

  /// Thread-safe project snapshot for background serialization.
  /// AppKit calls snapshot(contentType:) on a background thread,
  /// but Store.withState requires main-thread isolation.
  private let _project: OSAllocatedUnfairLock<BeigeProject>

  public init() {
    let project = BeigeProject.empty
    self._project = OSAllocatedUnfairLock(initialState: project)
    self.store = Self.makeStore(for: project)
  }

  public init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let project = try BeigeProject.load(from: data)
    self._project = OSAllocatedUnfairLock(initialState: project)
    self.store = Self.makeStore(for: project)
  }

  /// Creates a Store on the main thread.
  /// AppKit may call document init on a background thread, but Store.init
  /// asserts main-actor isolation, so we hop to main when needed.
  private static func makeStore(for project: BeigeProject) -> StoreOf<BeigeFeature> {
    let create = {
      Store(initialState: BeigeFeature.State(from: project)) {
        BeigeFeature()
      }
    }
    if Thread.isMainThread {
      return create()
    } else {
      return DispatchQueue.main.sync { create() }
    }
  }

  /// Called by the view layer on the main thread after mutations to keep the snapshot current.
  @MainActor
  public func updateSnapshot() {
    let project = store.withState { $0.project }
    _project.withLock { $0 = project }
    objectWillChange.send()
  }

  public func snapshot(contentType: UTType) throws -> Data {
    let project = _project.withLock { $0 }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(project)
  }

  public func fileWrapper(snapshot: Data, configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: snapshot)
  }
}
