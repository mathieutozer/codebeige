// Ported from Merrimo's Package/FeedbackKit (FeedbackClient.swift), with its triage Status from
// StoryForgeKit's copy. Unlike Merrimo, the app never talks to Notion: it sends the report to
// Code Beige's service (/api/feedback), which holds the Notion key, files the page, and only
// honours a Status from the owner (who has the service's upload token on their Mac).

import AppKit
import BeigeBrand
import ComposableArchitecture
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

// MARK: - Models

/// The kind of feedback. Raw values are the Feedback database's Type options.
public enum FeedbackType: String, CaseIterable, Sendable, Equatable, Codable {
  case bug = "Bug"
  case featureRequest = "Feature Request"
  case suggestion = "Suggestion"
  case question = "Question"
  case polish = "Polish"
  case performance = "Performance"
  case other = "Other"

  public var icon: String {
    switch self {
    case .bug: "ladybug.fill"
    case .featureRequest: "lightbulb.fill"
    case .suggestion: "text.bubble.fill"
    case .question: "questionmark.circle.fill"
    case .polish: "sparkles"
    case .performance: "speedometer"
    case .other: "ellipsis.circle.fill"
    }
  }
}

/// The Notion Status the owner can file with, so a report can wait before triage picks it up.
/// Raw values are the Feedback database's Status options (as in Merrimo).
public enum FeedbackStatus: String, CaseIterable, Sendable, Equatable, Codable {
  case new = "New"
  case needsInput = "Needs Input"
  case needsDesign = "Needs Design"
  case investigating = "Investigating"
  case future = "Future"
}

/// A screenshot, inline in the report.
public struct FeedbackScreenshot: Equatable, Sendable, Codable {
  public var filename: String
  public var contentType: String
  public var data: Data

  /// The service takes images up to this size.
  public static let maxBytes = 5 * 1024 * 1024

  /// The image as it can be sent: as it is when it fits, otherwise a JPEG, scaled down until it
  /// does. Nil for data that isn't an image.
  public static func fitting(_ data: Data, filename: String, maxBytes: Int = maxBytes) -> FeedbackScreenshot? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
      type.conforms(to: .image), CGImageSourceGetCount(source) > 0
    else { return nil }
    if data.count <= maxBytes, type == .png || type == .jpeg {
      return FeedbackScreenshot(filename: filename, contentType: type.preferredMIMEType ?? "image/png", data: data)
    }
    guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let name = (filename as NSString).deletingPathExtension + ".jpg"
    var scale = 1.0
    for _ in 0..<12 {
      if let jpeg = jpeg(image, scale: scale), jpeg.count <= maxBytes {
        return FeedbackScreenshot(filename: name, contentType: "image/jpeg", data: jpeg)
      }
      scale *= 0.75
    }
    return nil
  }

  private static func jpeg(_ image: CGImage, scale: Double) -> Data? {
    let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
    guard let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let scaled = context.makeImage() else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? output as Data : nil
  }
}

/// A feedback report, as sent to the service (its keys are the request's JSON keys).
public struct FeedbackReport: Equatable, Sendable, Codable {
  public var type: FeedbackType
  public var title: String
  public var description: String
  public var app: String
  public var appVersion: String
  public var gitSHA: String
  public var osVersion: String
  public var device: String
  public var wantsNotification: Bool
  /// Only sent when they asked to hear back.
  public var email: String?
  /// Only the owner's is sent; the service files everyone else's as New.
  public var status: FeedbackStatus?
  public var screenshots: [FeedbackScreenshot]

  public init(
    type: FeedbackType, title: String, description: String, app: String, appVersion: String, gitSHA: String,
    osVersion: String, device: String, wantsNotification: Bool, email: String?, status: FeedbackStatus?,
    screenshots: [FeedbackScreenshot]
  ) {
    self.type = type
    self.title = title
    self.description = description
    self.app = app
    self.appVersion = appVersion
    self.gitSHA = gitSHA
    self.osVersion = osVersion
    self.device = device
    self.wantsNotification = wantsNotification
    self.email = email
    self.status = status
    self.screenshots = screenshots
  }
}

/// What became of a report the service answered.
public enum FeedbackSubmission: Equatable, Sendable {
  /// Filed; the Notion page's address when the service gave one.
  case sent(URL?)
  /// Refused for good (bad report, too large, or a wrong owner token): sending again won't help.
  case rejected(String)
}

/// The service couldn't take the report now (offline, busy, rate-limited, not set up yet):
/// it waits on disk and goes again at the next launch.
public struct FeedbackRetryLater: Error, Equatable, Sendable {
  public var status: Int?
  public init(status: Int?) { self.status = status }
}

// MARK: - The request

public enum FeedbackRequest {
  public static let maxTitle = 200
  public static let maxDescription = 20_000
  public static let maxScreenshots = 4

  /// The POST to the service's /api/feedback. The owner's token goes in the Authorization
  /// header, and only then the Status; the email only with a request to hear back.
  public static func make(_ report: FeedbackReport, ownerToken: String?, service: URL) throws -> URLRequest {
    var body = report
    body.title = String(report.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTitle))
    body.description = String(report.description.prefix(maxDescription))
    let email = report.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    body.email = report.wantsNotification && !email.isEmpty ? email : nil
    body.status = ownerToken == nil ? nil : report.status
    body.screenshots = Array(report.screenshots.prefix(maxScreenshots))
    var request = URLRequest(url: service.appending(path: "api/feedback"))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let ownerToken { request.setValue("Bearer \(ownerToken)", forHTTPHeaderField: "Authorization") }
    request.httpBody = try JSONEncoder().encode(body)
    request.timeoutInterval = 60
    return request
  }

  /// 2xx: sent. 400, 401 and 413: rejected for good. Anything else (429, 5xx, a service
  /// that isn't there yet): try again later.
  public static func outcome(status: Int, body: Data) throws -> FeedbackSubmission {
    let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    switch status {
    case 200..<300:
      return .sent((json?["url"] as? String).flatMap(URL.init(string:)))
    case 400, 401, 413:
      return .rejected(json?["error"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status))
    default:
      throw FeedbackRetryLater(status: status)
    }
  }
}

// MARK: - Dependencies

/// Sends a report to the service.
public struct FeedbackClient: Sendable {
  public var submit: @Sendable (FeedbackReport) async throws -> FeedbackSubmission

  public init(submit: @escaping @Sendable (FeedbackReport) async throws -> FeedbackSubmission) {
    self.submit = submit
  }
}

extension FeedbackClient: DependencyKey {
  static let log = Logger(subsystem: "com.mathieutozer.codebeige", category: "Feedback")

  public static var liveValue: Self {
    .init { report in
      let request = try FeedbackRequest.make(report, ownerToken: FeedbackOwner.liveValue.token(), service: AppBrand.serviceURL)
      let data: Data, response: URLResponse
      do {
        (data, response) = try await URLSession.shared.data(for: request)
      } catch {
        throw FeedbackRetryLater(status: nil)
      }
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      let outcome = try FeedbackRequest.outcome(status: status, body: data)
      if case .rejected(let reason) = outcome {
        log.error("Feedback refused (\(status)): \(reason, privacy: .public)")
      }
      return outcome
    }
  }

  public static var testValue: Self {
    .init { _ in .sent(nil) }
  }
}

/// The owner of the app: whoever has the service's upload token on this Mac (only Code Beige's
/// developer does). They can file with a Status; nobody else sees the picker.
public struct FeedbackOwner: Sendable {
  public var token: @Sendable () -> String?

  public init(token: @escaping @Sendable () -> String?) {
    self.token = token
  }
}

extension FeedbackOwner: DependencyKey {
  /// Where scripts/release.sh reads the same token.
  static var tokenFile: URL {
    FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/codebeige/upload-token")
  }

  public static var liveValue: Self {
    .init {
      guard let text = try? String(contentsOf: tokenFile, encoding: .utf8) else { return nil }
      let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return token.isEmpty ? nil : token
    }
  }

  public static var testValue: Self { .init { nil } }
}

/// The app and Mac a report comes from.
public struct FeedbackDevice: Equatable, Sendable {
  public var app: String
  public var appVersion: String
  public var gitSHA: String
  public var osVersion: String
  public var device: String

  public init(app: String, appVersion: String, gitSHA: String, osVersion: String, device: String) {
    self.app = app
    self.appVersion = appVersion
    self.gitSHA = gitSHA
    self.osVersion = osVersion
    self.device = device
  }
}

extension FeedbackDevice: DependencyKey {
  public static var liveValue: Self {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "?"
    let build = info["CFBundleVersion"] as? String ?? "?"
    // "Version 26.1 (Build 25B78)" → "macOS 26.1 (25B78)"
    let os = ProcessInfo.processInfo.operatingSystemVersionString
      .replacingOccurrences(of: "Version ", with: "").replacingOccurrences(of: "Build ", with: "")
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var model = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("hw.model", &model, &size, nil, 0)
    return .init(
      app: AppBrand.name, appVersion: "\(version) (\(build))", gitSHA: info["GitCommitSHA"] as? String ?? "unknown",
      osVersion: "macOS \(os)", device: String(cString: model))
  }

  public static var testValue: Self {
    .init(app: AppBrand.name, appVersion: "0.0.0 (0)", gitSHA: "test", osVersion: "macOS test", device: "Test")
  }
}

extension DependencyValues {
  public var feedbackClient: FeedbackClient {
    get { self[FeedbackClient.self] }
    set { self[FeedbackClient.self] = newValue }
  }
  public var feedbackOwner: FeedbackOwner {
    get { self[FeedbackOwner.self] }
    set { self[FeedbackOwner.self] = newValue }
  }
  public var feedbackDevice: FeedbackDevice {
    get { self[FeedbackDevice.self] }
    set { self[FeedbackDevice.self] = newValue }
  }
}
