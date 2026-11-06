import Foundation
import GraphQLEditor

/// A GraphQL chat with Claude for Classic apps, hosted by Code Beige at
/// `/claude/graphql` on the loopback listener.
///
/// The Classic app speaks plain HTTP to Code Beige (10.0.2.2 from BasiliskII);
/// Code Beige calls Anthropic over HTTPS with the key from the Keychain, so the
/// key never leaves the Mac or travels unencrypted. Claude can take a while
/// to reply and Classic networking blocks, so `sendMessage` returns at once
/// and the app polls the thread until `replying` is false.
@MainActor
final class ClaudeChatService {
  static let shared = ClaudeChatService()
  static let path = "/claude/graphql"
  static let model = "claude-opus-5-5"

  private struct Message {
    let id: Int
    let role: String
    let text: String
  }

  @MainActor
  private final class Thread {
    let id: Int
    var title = "New Chat"
    var messages: [Message] = []
    /// The thread as the Messages API sees it. Assistant turns keep their
    /// whole `content` (thinking blocks included) so they can be sent back as-is.
    var history: [[String: Any]] = []
    var replying = false
    var error: String?
    var updated = Date()
    var reply: Task<Void, Never>?

    init(id: Int) { self.id = id }
  }

  private var threads: [Int: Thread] = [:]
  private var nextThreadID = 1
  private var nextMessageID = 1

  static let schema = MiniGraphQL.Schema(
    query: "Query",
    mutation: "Mutation",
    types: [
      .object("Query", [
        .init("threads", "[Thread!]!", "Chat threads, most recently active first."),
        .init("thread", "Thread", arguments: [("id", "ID!")], "One thread, or null if there's no such thread."),
        .init("ready", "Boolean!", "Whether an Anthropic API key is set up in \(AppBrand.name)."),
        .init("model", "String!", "The Claude model replying."),
      ]),
      .object("Mutation", [
        .init("newThread", "Thread!", "Starts an empty thread."),
        .init("sendMessage", "Thread!", arguments: [("threadId", "ID!"), ("text", "String!")],
          "Adds your message to a thread and starts Claude's reply. Poll the thread until replying is false."),
        .init("deleteThread", "Boolean!", arguments: [("id", "ID!")], "Deletes a thread; false if there was none."),
      ]),
      .object("Thread", [
        .init("id", "ID!"),
        .init("title", "String!", "The start of the first message, or New Chat."),
        .init("replying", "Boolean!", "True while Claude is writing a reply."),
        .init("error", "String", "Why the last reply failed, if it did."),
        .init("messages", "[Message!]!", arguments: [("last", "Int")], "Messages, oldest first; `last` keeps only the newest few."),
      ], description: "A chat with Claude, kept by \(AppBrand.name) while it's open."),
      .object("Message", [
        .init("id", "ID!"),
        .init("role", "Role!"),
        .init("text", "String!"),
      ]),
      .enumeration("Role", ["USER", "ASSISTANT"]),
    ]
  )

  private static let systemPrompt = """
    You're chatting with someone through a small chat app running on a classic \
    Macintosh with System 7. Reply in plain text: no Markdown, emoji or tables. \
    Keep replies to a few sentences, since the window is small.
    """

  static var endpoints: [String: Any] {
    [
      "service": "claude",
      "editor_url": "http://127.0.0.1:\(MCPServer.port)\(path)",
      "emulator_url": "http://10.0.2.2:\(MCPServer.port)\(path)",
      "model": model,
      "key_configured": AnthropicAPIKey.isSet,
      "requires": "An Anthropic API key, entered in \(AppBrand.name)'s API inspector when the project's API URL is this service. Keep \(AppBrand.name) open; BasiliskII must use ether slirp.",
    ]
  }

  // MARK: - HTTP

  func handle(_ request: HTTPRequest) async -> HTTPResponse {
    guard request.method == "POST" else { return HTTPResponse(status: 405, headers: ["Allow": "POST"]) }
    // JSON is UTF-8, but a Classic client may send Mac Roman text as is.
    var data = request.body
    if String(data: data, encoding: .utf8) == nil, let text = String(data: data, encoding: .macOSRoman) {
      data = Data(text.utf8)
    }
    guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .json(["errors": [["message": "Expected a GraphQL request in a JSON body."]]], status: 400)
    }
    let result = await MiniGraphQL.execute(body, schema: Self.schema) { _, field, arguments in
      try self.resolve(field, arguments)
    }
    return .json(result)
  }

  private func resolve(_ field: String, _ arguments: [String: Any]) throws -> Any? {
    switch field {
    case "threads":
      return threads.values.sorted { $0.updated > $1.updated }.map(describe)
    case "thread":
      return thread(arguments["id"]).map(describe)
    case "ready":
      return AnthropicAPIKey.isSet
    case "model":
      return Self.model
    case "newThread":
      let thread = Thread(id: nextThreadID)
      nextThreadID += 1
      threads[thread.id] = thread
      return describe(thread)
    case "sendMessage":
      guard let thread = thread(arguments["threadId"]) else { throw MiniGraphQL.Failure(message: "There's no such thread.") }
      try send(arguments["text"] as? String ?? "", in: thread)
      return describe(thread)
    case "deleteThread":
      guard let thread = thread(arguments["id"]) else { return false }
      thread.reply?.cancel()
      threads[thread.id] = nil
      return true
    default:
      return nil
    }
  }

  /// IDs arrive as strings (ID!) but some clients send numbers.
  private func thread(_ id: Any?) -> Thread? {
    let number = (id as? Int) ?? (id as? String).flatMap { Int($0) }
    return number.flatMap { threads[$0] }
  }

  private func describe(_ thread: Thread) -> [String: Any] {
    let messages = thread.messages
    let last: MiniGraphQL.Resolver = { arguments in
      let shown = (arguments["last"] as? Int).map { Array(messages.suffix(max(0, $0))) } ?? messages
      return shown.map { ["__typename": "Message", "id": String($0.id), "role": $0.role, "text": $0.text] }
    }
    return [
      "__typename": "Thread",
      "id": String(thread.id),
      "title": thread.title,
      "replying": thread.replying,
      "error": thread.error ?? NSNull(),
      "messages": last,
    ]
  }

  // MARK: - Claude

  private func send(_ text: String, in thread: Thread) throws {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw MiniGraphQL.Failure(message: "The message is empty.") }
    guard !thread.replying else { throw MiniGraphQL.Failure(message: "Claude is still replying in this thread.") }
    guard let key = AnthropicAPIKey.value, !key.isEmpty else {
      thread.error = "Add your Anthropic API key in \(AppBrand.name): select API in the project sidebar."
      return
    }
    if thread.messages.isEmpty {
      let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
      thread.title = firstLine.count > 28 ? String(firstLine.prefix(27)) + "…" : firstLine
    }
    thread.messages.append(Message(id: nextMessageID, role: "USER", text: text))
    nextMessageID += 1
    thread.history.append(["role": "user", "content": text])
    thread.replying = true
    thread.error = nil
    thread.updated = Date()
    thread.reply = Task {
      let started = Date()
      do {
        let (content, replyText) = try await Self.requestReply(history: thread.history, key: key)
        guard !Task.isCancelled else { return }
        thread.history.append(["role": "assistant", "content": content])
        thread.messages.append(Message(id: nextMessageID, role: "ASSISTANT", text: replyText))
        nextMessageID += 1
        SampleServices.log(service: "claude", status: 200, bytes: replyText.utf8.count, started: started)
      } catch {
        guard !Task.isCancelled else { return }
        // Keep the user's message on screen, but out of the history, so the
        // next message doesn't follow an unanswered one.
        thread.history.removeLast()
        thread.error = (error as? MiniGraphQL.Failure)?.message ?? error.localizedDescription
        SampleServices.log(service: "claude", status: 502, bytes: 0, started: started, error: thread.error ?? "")
      }
      thread.replying = false
      thread.updated = Date()
    }
  }

  /// One Messages API call, over HTTPS with the key from the Keychain.
  private static func requestReply(history: [[String: Any]], key: String) async throws -> (content: [Any], text: String) {
    var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 120)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(key, forHTTPHeaderField: "x-api-key")
    request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    // If a safety classifier declines, retry on the model Anthropic recommends.
    request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
    let body: [String: Any] = [
      "model": model,
      "max_tokens": 16000,
      "system": systemPrompt,
      "messages": history,
      "output_config": ["effort": "low"],
      "fallbacks": "default",
    ]
    request.httpBody = try JSONSerialization.data(withJSONObject: body)

    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    guard status == 200, let json else {
      let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "Anthropic returned HTTP \(status)."
      throw MiniGraphQL.Failure(message: status == 401 ? "Anthropic didn't accept the API key set up in \(AppBrand.name)." : message)
    }
    if json["stop_reason"] as? String == "refusal" {
      throw MiniGraphQL.Failure(message: "Claude declined to answer that.")
    }
    let content = json["content"] as? [[String: Any]] ?? []
    let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
    guard !text.isEmpty else { throw MiniGraphQL.Failure(message: "Claude's reply was empty.") }
    return (content, text)
  }
}
