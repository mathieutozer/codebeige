import AppKit
import ComposableArchitecture
import Foundation
import Testing

@testable import BeigeKit

struct FeedbackRequestTests {
  private let service = URL(string: "https://codebeige.example")!

  private func report(
    title: String = "  The window is blank  ", wantsNotification: Bool = false, email: String? = nil,
    status: FeedbackStatus? = nil
  ) -> FeedbackReport {
    FeedbackReport(
      type: .bug, title: title, description: "It happens every time.", app: "Code Beige",
      appVersion: "0.1.1 (17)", gitSHA: "0f6caa76a", osVersion: "macOS 26.1 (25B78)", device: "Mac16,10",
      wantsNotification: wantsNotification, email: email, status: status,
      screenshots: [FeedbackScreenshot(filename: "window.png", contentType: "image/png", data: Data([1, 2, 3]))])
  }

  private func json(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  @Test func postsTheReportToTheService() throws {
    let request = try FeedbackRequest.make(report(), ownerToken: nil, service: service)
    #expect(request.url?.absoluteString == "https://codebeige.example/api/feedback")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    let body = try json(request)
    #expect(body["type"] as? String == "Bug")
    #expect(body["title"] as? String == "The window is blank")
    #expect(body["description"] as? String == "It happens every time.")
    #expect(body["app"] as? String == "Code Beige")
    #expect(body["appVersion"] as? String == "0.1.1 (17)")
    #expect(body["gitSHA"] as? String == "0f6caa76a")
    #expect(body["osVersion"] as? String == "macOS 26.1 (25B78)")
    #expect(body["device"] as? String == "Mac16,10")
    #expect(body["wantsNotification"] as? Bool == false)
    let shots = try #require(body["screenshots"] as? [[String: Any]])
    #expect(shots.count == 1)
    #expect(shots[0]["filename"] as? String == "window.png")
    #expect(shots[0]["contentType"] as? String == "image/png")
    #expect(shots[0]["data"] as? String == Data([1, 2, 3]).base64EncodedString())
  }

  @Test func onlyTheOwnerSendsATokenAndAStatus() throws {
    let anyone = try FeedbackRequest.make(report(status: .future), ownerToken: nil, service: service)
    #expect(anyone.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(try json(anyone)["status"] == nil)
    let owner = try FeedbackRequest.make(report(status: .future), ownerToken: "secret", service: service)
    #expect(owner.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    #expect(try json(owner)["status"] as? String == "Future")
  }

  @Test func theEmailGoesOnlyWithANotifyRequest() throws {
    let quiet = try FeedbackRequest.make(report(email: "me@example.com"), ownerToken: nil, service: service)
    #expect(try json(quiet)["email"] == nil)
    let empty = try FeedbackRequest.make(report(wantsNotification: true, email: "  "), ownerToken: nil, service: service)
    #expect(try json(empty)["email"] == nil)
    let notify = try FeedbackRequest.make(report(wantsNotification: true, email: " me@example.com "), ownerToken: nil, service: service)
    #expect(try json(notify)["email"] as? String == "me@example.com")
    #expect(try json(notify)["wantsNotification"] as? Bool == true)
  }

  @Test func keepsWithinTheServicesLimits() throws {
    var big = report(title: String(repeating: "t", count: 300))
    big.description = String(repeating: "d", count: 25_000)
    big.screenshots = Array(repeating: big.screenshots[0], count: 6)
    let body = try json(try FeedbackRequest.make(big, ownerToken: nil, service: service))
    #expect((body["title"] as? String)?.count == 200)
    #expect((body["description"] as? String)?.count == 20_000)
    #expect((body["screenshots"] as? [Any])?.count == 4)
  }

  @Test func sentRejectedOrRetryLater() throws {
    #expect(try FeedbackRequest.outcome(status: 201, body: Data(#"{"url":"https://notion.so/p"}"#.utf8)) == .sent(URL(string: "https://notion.so/p")))
    for status in [400, 401, 413] {
      guard case .rejected = try FeedbackRequest.outcome(status: status, body: Data(#"{"error":"no"}"#.utf8)) else {
        Issue.record("\(status) should be rejected, not retried")
        continue
      }
    }
    for status in [404, 429, 500, 502, 503] {
      #expect(throws: FeedbackRetryLater.self) { try FeedbackRequest.outcome(status: status, body: Data()) }
    }
  }
}

struct FeedbackScreenshotTests {
  private func png(width: Int, height: Int) -> Data {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3,
      hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    // Noise, so the PNG doesn't compress away.
    var seed: UInt32 = 12345
    let pixels = rep.bitmapData!
    for index in 0..<(rep.bytesPerRow * height) {
      seed = seed &* 1_103_515_245 &+ 12345
      pixels[index] = UInt8(truncatingIfNeeded: seed >> 16)
    }
    return rep.representation(using: .png, properties: [:])!
  }

  @Test func aSmallImageGoesAsItIs() {
    let data = png(width: 20, height: 20)
    let shot = FeedbackScreenshot.fitting(data, filename: "small.png", maxBytes: 1_000_000)
    #expect(shot == FeedbackScreenshot(filename: "small.png", contentType: "image/png", data: data))
  }

  @Test func aLargeImageIsMadeSmallerAsAJPEG() throws {
    let data = png(width: 400, height: 400)
    let shot = try #require(FeedbackScreenshot.fitting(data, filename: "big.png", maxBytes: data.count / 4))
    #expect(shot.contentType == "image/jpeg")
    #expect(shot.filename == "big.jpg")
    #expect(shot.data.count <= data.count / 4)
    #expect(NSImage(data: shot.data) != nil)
  }

  @Test func somethingThatIsntAnImageIsLeftOut() {
    #expect(FeedbackScreenshot.fitting(Data("hello".utf8), filename: "notes.txt", maxBytes: 3) == nil)
  }
}

@MainActor
struct FeedbackFeatureTests {
  private let device = FeedbackDevice(
    app: "Code Beige", appVersion: "0.1.1 (17)", gitSHA: "0f6caa76a", osVersion: "macOS 26.1 (25B78)", device: "Mac16,10")

  private func store(owner: Bool = false, client: FeedbackClient = .init(submit: { _ in .sent(nil) }), queue: FeedbackQueue = .testValue) -> TestStoreOf<FeedbackFeature> {
    TestStore(initialState: FeedbackFeature.State()) { FeedbackFeature() } withDependencies: {
      $0.feedbackOwner = FeedbackOwner(token: { owner ? "secret" : nil })
      $0.feedbackClient = client
      $0.feedbackQueue = queue
      $0.feedbackDevice = device
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 1_000))
    }
  }

  @Test func showStartsAFreshFormAndOnlyTheOwnerCanTriage() async {
    let anyone = store()
    await anyone.send(.show) { $0.isPresented = true }
    let owner = store(owner: true)
    await owner.send(.show) {
      $0.isPresented = true
      $0.canTriage = true
    }
  }

  @Test func showingAnOpenFormKeepsTheDraft() async {
    let store = store()
    await store.send(.show) { $0.isPresented = true }
    await store.send(.binding(.set(\.title, "Draft"))) { $0.title = "Draft" }
    await store.send(.show)
    await store.send(.dismiss) { $0.isPresented = false }
  }

  @Test func submitClosesAtOnceAndSendsWhatTheFormSays() async {
    let sent = LockIsolated<[FeedbackReport]>([])
    let store = store(client: .init(submit: { report in sent.withValue { $0.append(report) }; return .sent(nil) }))
    await store.send(.show) { $0.isPresented = true }
    await store.send(.binding(.set(\.feedbackType, .polish))) { $0.feedbackType = .polish }
    await store.send(.binding(.set(\.title, "Ragged edge"))) { $0.title = "Ragged edge" }
    await store.send(.binding(.set(\.description, "On the inspector."))) { $0.description = "On the inspector." }
    await store.send(.binding(.set(\.email, "me@example.com"))) { $0.email = "me@example.com" }
    await store.send(.submit) { $0.isPresented = false }
    await store.finish()
    #expect(sent.value == [
      FeedbackReport(
        type: .polish, title: "Ragged edge", description: "On the inspector.", app: "Code Beige", appVersion: "0.1.1 (17)",
        gitSHA: "0f6caa76a", osVersion: "macOS 26.1 (25B78)", device: "Mac16,10", wantsNotification: false, email: nil,
        status: nil, screenshots: [])
    ])
  }

  @Test func theOwnersStatusAndANotifyEmailGoWithTheReport() async {
    let sent = LockIsolated<[FeedbackReport]>([])
    let store = store(owner: true, client: .init(submit: { report in sent.withValue { $0.append(report) }; return .sent(nil) }))
    await store.send(.show) {
      $0.isPresented = true
      $0.canTriage = true
    }
    await store.send(.binding(.set(\.title, "Later"))) { $0.title = "Later" }
    await store.send(.binding(.set(\.notionStatus, .needsDesign))) { $0.notionStatus = .needsDesign }
    await store.send(.binding(.set(\.wantsNotification, true))) { $0.wantsNotification = true }
    await store.send(.binding(.set(\.email, "me@example.com"))) { $0.email = "me@example.com" }
    await store.send(.submit) { $0.isPresented = false }
    await store.finish()
    #expect(sent.value.first?.status == .needsDesign)
    #expect(sent.value.first?.email == "me@example.com")
    #expect(sent.value.first?.wantsNotification == true)
  }

  @Test func aReportThatCantBeSentNowWaitsOnDisk() async {
    let saved = LockIsolated<[PendingFeedback]>([])
    let store = store(
      client: .init(submit: { _ in throw FeedbackRetryLater(status: 503) }),
      queue: FeedbackQueue(save: { item in saved.withValue { $0.append(item) } }, loadAll: { [] }, remove: { _ in }))
    await store.send(.show) { $0.isPresented = true }
    await store.send(.binding(.set(\.title, "Offline"))) { $0.title = "Offline" }
    await store.send(.submit) { $0.isPresented = false }
    await store.finish()
    #expect(saved.value.map(\.report.title) == ["Offline"])
    #expect(saved.value.first?.createdAt == Date(timeIntervalSince1970: 1_000))
  }

  @Test func aRejectedReportIsntQueued() async {
    let saved = LockIsolated<[PendingFeedback]>([])
    let store = store(
      client: .init(submit: { _ in .rejected("The title is empty") }),
      queue: FeedbackQueue(save: { item in saved.withValue { $0.append(item) } }, loadAll: { [] }, remove: { _ in }))
    await store.send(.show) { $0.isPresented = true }
    await store.send(.binding(.set(\.title, "x"))) { $0.title = "x" }
    await store.send(.submit) { $0.isPresented = false }
    await store.finish()
    #expect(saved.value.isEmpty)
  }

  @Test func retryPendingSendsWhatWaitedAndKeepsWhatStillFails() async {
    let waiting = ["sends", "rejected", "offline"].map { id in
      PendingFeedback(
        id: id,
        report: FeedbackReport(
          type: .bug, title: id, description: "", app: "Code Beige", appVersion: "", gitSHA: "", osVersion: "", device: "",
          wantsNotification: false, email: nil, status: nil, screenshots: []),
        createdAt: Date(timeIntervalSince1970: 0))
    }
    let removed = LockIsolated<[String]>([])
    let store = store(
      client: .init(submit: { report in
        switch report.title {
        case "sends": return .sent(nil)
        case "rejected": return .rejected("Bad")
        default: throw FeedbackRetryLater(status: nil)
        }
      }),
      queue: FeedbackQueue(
        save: { _ in }, loadAll: { waiting },
        remove: { id in removed.withValue { $0.append(id) } }))
    await store.send(.retryPending)
    await store.finish()
    #expect(removed.value == ["sends", "rejected"])
  }

  @Test func attachmentsStopAtFour() async {
    let store = store()
    for index in 0..<4 {
      let image = FeedbackFeature.AttachedImage(id: UUID(index), data: Data([UInt8(index)]), filename: "\(index).png")
      await store.send(.addAttachedImage(image)) { $0.attachedImages.append(image) }
    }
    await store.send(.addAttachedImage(.init(id: UUID(9), data: Data([9]), filename: "9.png")))
  }
}
