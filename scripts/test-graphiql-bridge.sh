#!/bin/bash
# Integration test of the actual WKWebView/GraphiQL schema bridge. Run in a
# macOS GUI session with Code Beige open; the default endpoint is its SWAPI proxy.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
temporary=$(mktemp -d "${TMPDIR:-/tmp}/codebeige-graphiql-test.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
cat > "$temporary/Bundle.swift" <<'SWIFT'
import Foundation
extension Bundle { static var module: Bundle { .main } }
SWIFT
cat > "$temporary/Test.swift" <<'SWIFT'
import AppKit
import Foundation
import WebKit

@main struct BridgeTest {
  @MainActor static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let endpoint = CommandLine.arguments[1]
    var schemaBytes = 0
    var resolved = false
    let coordinator = GraphiQLWebView.Coordinator(headers: [:], onQueryChanged: { value in
      if value == "bridge-resolved" { resolved = true }
    }, onSchemaFetched: { schema in
      // Callback runs on the main actor in this integration test.
      MainActor.assumeIsolated { schemaBytes = schema.utf8.count; resolved = true }
    }, onReady: {})
    coordinator.lastServerURL = endpoint
    let config = WKWebViewConfiguration()
    config.userContentController.add(coordinator, name: "bridge")
    let web = WKWebView(frame: NSRect(x:0,y:0,width:620,height:390), configuration:config)
    coordinator.webView = web
    coordinator.lastQuery = "query { allFilms { films { title } } }"
    web.loadFileURL(URL(fileURLWithPath: CommandLine.arguments[2]), allowingReadAccessTo: URL(fileURLWithPath: CommandLine.arguments[2]).deletingLastPathComponent())
    let deadline = Date().addingTimeInterval(40)
    while !resolved && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }
    guard resolved && schemaBytes > 16384 else { fatalError("Schema bridge failed: resolved=\(resolved), bytes=\(schemaBytes)") }
    print("PASS: Full GraphiQL IDE loaded and introspected \(schemaBytes)-byte schema to native docs state")
  }
}
SWIFT
swiftc -swift-version 6 "$repo/Package/BeigeKit/Sources/GraphQLEditor/GraphiQLWebView.swift" \
  "$temporary/Bundle.swift" "$temporary/Test.swift" -o "$temporary/check"
"$temporary/check" "${1:-http://127.0.0.1:7341/starwars/graphql}" \
  "$repo/Package/BeigeKit/Sources/GraphQLEditor/Resources/graphiql.html"
