import Foundation
import Testing

@testable import GraphQLEditor

private let chatSchema = """
  {"data":{"__schema":{"queryType":{"name":"Query"},"mutationType":{"name":"Mutation"},"subscriptionType":null,"types":[
  {"kind":"OBJECT","name":"Query","fields":[
    {"name":"threads","description":"Chat threads.","args":[],"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"LIST","name":null,"ofType":{"kind":"NON_NULL","name":null,"ofType":{"kind":"OBJECT","name":"Thread","ofType":null}}}}},
    {"name":"thread","description":"One thread.","args":[{"name":"id","description":null,"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"ID","ofType":null}},"defaultValue":null}],"type":{"kind":"OBJECT","name":"Thread","ofType":null}}]},
  {"kind":"OBJECT","name":"Mutation","fields":[
    {"name":"sendMessage","args":[{"name":"threadId","type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"ID","ofType":null}}},{"name":"text","type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"String","ofType":null}}}],"type":{"kind":"OBJECT","name":"Thread","ofType":null}}]},
  {"kind":"OBJECT","name":"Thread","description":"A chat.","fields":[
    {"name":"id","args":[],"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"ID","ofType":null}}},
    {"name":"title","args":[],"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"String","ofType":null}}},
    {"name":"messages","args":[{"name":"last","type":{"kind":"SCALAR","name":"Int","ofType":null}}],"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"LIST","name":null,"ofType":{"kind":"OBJECT","name":"Message","ofType":null}}}}]},
  {"kind":"OBJECT","name":"Message","fields":[
    {"name":"role","args":[],"type":{"kind":"ENUM","name":"Role","ofType":null}},
    {"name":"text","args":[],"type":{"kind":"SCALAR","name":"String","ofType":null}}]},
  {"kind":"ENUM","name":"Role","enumValues":[{"name":"USER"},{"name":"ASSISTANT"}]},
  {"kind":"SCALAR","name":"ID"},{"kind":"SCALAR","name":"String"},{"kind":"SCALAR","name":"Int"},{"kind":"SCALAR","name":"Boolean"}
  ]}}}
  """

var testSchema: GraphQLSchema { try! GraphQLSchema.fromIntrospection(Data(chatSchema.utf8)) }

@Suite struct GraphQLFormatterTests {
  @Test func formatsSelectionsOnePerLine() {
    let formatted = GraphQLFormatter.format(
      "query Chat($threadId: ID!) { threads { ...ThreadSummary } thread(id: $threadId) { title } }")
    #expect(
      formatted == """
        query Chat($threadId: ID!) {
          threads {
            ...ThreadSummary
          }
          thread(id: $threadId) {
            title
          }
        }
        """)
  }

  @Test func keepsArgumentsValuesAndComments() {
    let formatted = GraphQLFormatter.format(
      "# top\nquery A($ids: [ID!]! = [1 2]) { me: viewer @include(if: $x) { name # who\n ... on User { id } friends(first: 10 after: \"abc\") { id } } }\nfragment F on Film { title }"
    )
    #expect(
      formatted == """
        # top
        query A($ids: [ID!]! = [1, 2]) {
          me: viewer @include(if: $x) {
            name # who
            ... on User {
              id
            }
            friends(first: 10, after: "abc") {
              id
            }
          }
        }

        fragment F on Film {
          title
        }
        """)
    #expect(GraphQLFormatter.format(formatted) == formatted)
  }
}

@Suite struct GraphQLCompletionTests {
  private func complete(_ marked: String, fragments: [(String, String)] = []) -> [String] {
    let cursor = (marked as NSString).range(of: "|").location
    let text = (marked as NSString).replacingCharacters(in: NSRange(location: cursor, length: 1), with: "")
    var completion = GraphQLCompletion(schema: testSchema)
    completion.fragments = fragments.map { (name: $0.0, typeCondition: $0.1) }
    return completion.complete(text, at: cursor)?.items.map(\.label) ?? []
  }

  @Test func completesFieldsOfTheEnclosingType() {
    #expect(complete("query Q { th|") == ["threads", "thread"])
    #expect(complete("query Q { thread(id: \"1\") { messages(last: 3) { r| } } }") == ["role"])
    #expect(complete("mutation M { |") == ["sendMessage", "__typename"])
    #expect(complete("fragment F on Thread { id ti| }") == ["title"])
    #expect(complete("query Q { a: thr| }") == ["threads", "thread"])
  }

  @Test func completesArgumentsVariablesAndValues() {
    #expect(complete("query Q { thread(|) }") == ["id"])
    #expect(complete("mutation M($t: ID!) { sendMessage(threadId: $t, |) }") == ["text"])
    #expect(complete("mutation M($t: ID!) { sendMessage(threadId: $|) }") == ["t"])
    #expect(complete("mutation M($t: ID!) { sendMessage(threadId: |) }") == ["$t"])
  }

  @Test func completesFragmentsTypesAndKeywords() {
    let fragments = [("ThreadSummary", "Thread"), ("ChatMessage", "Message")]
    #expect(complete("query Q { thread(id: 1) { ...| } }", fragments: fragments) == ["ThreadSummary", "on"])
    #expect(complete("fragment F on |").contains("Thread"))
    #expect(complete("query Q($x: |) { a }") == ["Boolean", "ID", "Int", "Role", "String"])
    #expect(complete("|") == ["query", "mutation", "subscription", "fragment"])
  }

  @Test func staysQuietInCommentsAndStrings() {
    #expect(complete("query Q { # thr|\n }").isEmpty)
    #expect(complete("query Q { thread(id: \"th|\") }").isEmpty)
  }
}

@Suite struct GraphQLDefinitionsTests {
  @Test func splitsDefinitionsWithTheirComments() {
    let definitions = GraphQLDefinitions.split(
      "query A { a } fragment F on Thread { title }\n# Sends\nmutation M($x: ID!) { send(text: \"{\") { id } }")
    #expect(definitions.map(\.name) == ["A", "F", "M"])
    #expect(definitions.map(\.operationType) == [.query, .fragment, .mutation])
    #expect(definitions[1].typeCondition == "Thread")
    #expect(definitions[2].source == "# Sends\nmutation M($x: ID!) { send(text: \"{\") { id } }")
  }
}

@Suite struct JSONTextTests {
  @Test func prettyPrintsInServerOrder() {
    let text = JSONText.prettyPrinted(Data(#"{"data":{"z":1,"a":[{"t":"x, y"},{}],"e":[]}}"#.utf8))
    #expect(
      text == """
        {
          "data": {
            "z": 1,
            "a": [
              {
                "t": "x, y"
              },
              {}
            ],
            "e": []
          }
        }
        """)
  }
}
