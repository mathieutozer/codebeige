import Foundation

/// `codebeige://supporter?key=…`: the link on the key service's thank-you page and in its email,
/// which enters the key in one click.
public enum SupporterLink {
  /// The key a supporter link carries; nil for any other URL.
  public static func key(from url: URL) -> String? {
    guard url.scheme?.lowercased() == AppBrand.urlScheme, url.host?.lowercased() == "supporter",
      let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "key" })?.value,
      !key.isEmpty
    else { return nil }
    return key
  }
}
