import BeigeModels
import Foundation
import Testing

/// `BindingDefinition.changeActionId` is backward-compatible: documents
/// without it must round-trip unchanged (no key added), and documents
/// with it decode to nil when the key is absent.
@Suite struct BindingDefinitionCodingTests {
  @Test func nilChangeActionIdEncodesNoKey() throws {
    let binding = BindingDefinition(id: "status", type: .text, cppStateField: "statusText")
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(binding)) as? [String: Any]
    #expect(json != nil)
    #expect(json?.keys.contains("changeActionId") == false)
    // Exactly the old key set, so existing documents re-encode unchanged.
    #expect(Set(json!.keys) == ["id", "type", "description", "cppStateField"])
  }

  @Test func changeActionIdEncodesAndRoundTrips() throws {
    var binding = BindingDefinition(id: "status", type: .text, cppStateField: "statusText")
    binding.changeActionId = "statusChanged"
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(binding)) as? [String: Any]
    #expect(json?["changeActionId"] as? String == "statusChanged")
    let decoded = try JSONDecoder().decode(BindingDefinition.self, from: JSONSerialization.data(withJSONObject: json!))
    #expect(decoded == binding)
    #expect(decoded.changeActionId == "statusChanged")
  }

  @Test func aMissingChangeActionIdDecodesNil() throws {
    let json: [String: Any] = [
      "id": "status", "type": "text", "description": "", "cppStateField": "statusText"
    ]
    let decoded = try JSONDecoder().decode(BindingDefinition.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.changeActionId == nil)
    #expect(decoded.cppStateField == "statusText")
  }
}
