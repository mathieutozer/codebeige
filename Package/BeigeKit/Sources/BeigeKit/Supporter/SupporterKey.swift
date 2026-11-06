import CryptoKit
import Foundation

/// A supporter key: `base64url(JSON payload).base64url(Ed25519 signature)`, made by the key
/// service when someone buys one. It's checked here, offline, against the public key the app
/// carries, so it works on every Mac the supporter uses, with nothing to activate.
public struct SupporterKey: Equatable, Sendable {
  /// The key as entered, without the whitespace or quotes it may have arrived in.
  public let token: String
  /// The name for the supporter badge.
  public let name: String
  /// The day it was bought, YYYY-MM-DD.
  public let issued: String
  /// The purchase it came from.
  public let purchase: String

  private struct Payload: Decodable {
    let version: Int
    let product: String
    let name: String
    let issued: String
    let purchase: String
  }

  /// The key in `text`, if it's one the key service signed. Whitespace anywhere (an email may
  /// wrap it) and quotes around it are ignored.
  public static func verify(_ text: String, publicKey: Data) throws(SupporterKeyError) -> SupporterKey {
    var token = String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    while let first = token.first, let last = token.last, token.count > 1, first == last, first == "\"" || first == "'" {
      token = String(token.dropFirst().dropLast())
    }
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2, let payload = Data(base64URL: parts[0]), let signature = Data(base64URL: parts[1]) else {
      throw .malformed
    }
    guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
      key.isValidSignature(signature, for: payload)
    else { throw .badSignature }
    guard let decoded = try? JSONDecoder().decode(Payload.self, from: payload) else { throw .malformed }
    guard decoded.version == 1, decoded.product == "supporter" else { throw .unsupported }
    return SupporterKey(token: token, name: decoded.name, issued: decoded.issued, purchase: decoded.purchase)
  }
}

public enum SupporterKeyError: Error, Equatable {
  case malformed
  case badSignature
  /// A newer key version, or a product this app doesn't know.
  case unsupported

  public var message: String {
    switch self {
    case .malformed: "That doesn't look like a supporter key. Copy the whole key from your email or the thank-you page."
    case .badSignature: "This key wasn't issued for \(AppBrand.name). Check it was copied exactly."
    case .unsupported: "This key is for a newer \(AppBrand.name). Update to use it."
    }
  }
}

extension Data {
  /// Decodes unpadded base64url, as the key service writes it; nil for anything else.
  init?(base64URL text: Substring) {
    guard !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
      return nil
    }
    var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    self.init(base64Encoded: base64)
  }
}
