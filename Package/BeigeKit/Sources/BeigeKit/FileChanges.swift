import AppKit

/// Yields whenever the file at `url` changes, including when it is replaced
/// by an atomic save (written elsewhere, then renamed over the original).
///
/// A vnode watch follows the file descriptor, so once the original file is
/// renamed away or deleted the watch is re-armed on whatever is now at `url`.
func fileChanges(at url: URL) -> AsyncStream<Void> {
  AsyncStream { continuation in
    let task = Task {
      while !Task.isCancelled {
        for await event in fileEvents(atPath: url.path) {
          continuation.yield()
          if !event.isDisjoint(with: [.delete, .rename]) { break }
        }
        // Give an atomic save a moment to put the new file in place.
        try? await Task.sleep(for: .milliseconds(100))
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
  }
}

private func fileEvents(atPath path: String) -> AsyncStream<DispatchSource.FileSystemEvent> {
  AsyncStream { continuation in
    let fd = open(path, O_EVTONLY)
    guard fd >= 0 else {
      continuation.finish()
      return
    }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd,
      eventMask: [.write, .extend, .delete, .rename],
      queue: .global()
    )
    source.setEventHandler { continuation.yield(source.data) }
    source.setCancelHandler { close(fd) }
    continuation.onTermination = { _ in source.cancel() }
    source.resume()
  }
}

/// Tells the open document that `url` was changed by someone else and has
/// been read back in, so its next save doesn't report a conflict.
@MainActor
func acknowledgeExternalChange(to url: URL) {
  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
  NSDocumentController.shared.document(for: url)?.fileModificationDate = modified
}

/// Yields whenever anything under `directory` changes, recursively (FSEvents),
/// ignoring Git's own bookkeeping. Bursts are coalesced by `latency`.
func directoryChanges(at directory: URL, latency: TimeInterval = 0.3) -> AsyncStream<Void> {
  AsyncStream { continuation in
    let box = FSEventsBox(continuation)
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: nil, release: nil, copyDescription: nil
    )
    let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
      guard let info else { return }
      let box = Unmanaged<FSEventsBox>.fromOpaque(info).takeUnretainedValue()
      let changed = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
      if changed.contains(where: { !$0.contains("/.git/") && !$0.hasSuffix("/.git") }) {
        box.continuation.yield()
      }
    }
    guard
      let stream = FSEventStreamCreate(
        nil, callback, &context, [directory.path] as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
      )
    else {
      continuation.finish()
      return
    }
    box.stream = stream
    FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "codebeige.directory-changes"))
    FSEventStreamStart(stream)
    continuation.onTermination = { _ in box.stop() }
  }
}

/// Keeps the continuation and stream alive for the FSEvents callback.
private final class FSEventsBox: @unchecked Sendable {
  let continuation: AsyncStream<Void>.Continuation
  var stream: FSEventStreamRef?

  init(_ continuation: AsyncStream<Void>.Continuation) {
    self.continuation = continuation
  }

  func stop() {
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    self.stream = nil
  }
}
