import BeigeModels
import Testing

/// The plug table: what each view type can connect, as Sends, Value and
/// Edits send, and which actions a Sends plug can carry. The generator and
/// the editor both read it, so it pins what a connection means.
@Suite struct PlugsTests {
  @Test func aTextFieldHasSendsValueAndEditsSend() {
    let plugs = Plugs.plugs(for: .textField)
    #expect(plugs.map(\.kind) == [.sends, .value, .editsSend])
    #expect(plugs[0].parameters == [CppField(name: "text", cppType: "std::string")])
    #expect(plugs[1].bindingTypes == [.text])
  }

  @Test func aButtonOnlySends() {
    #expect(Plugs.plugs(for: .button).map(\.kind) == [.sends])
    #expect(Plugs.plugs(for: .button)[0].parameters.isEmpty)
  }

  @Test func aDatePickerSendsYearMonthDay() {
    #expect(Plugs.plugs(for: .datePicker)[0].parameters.map(\.name) == ["year", "month", "day"])
  }

  @Test func aTextLabelOnlyHasAValue() {
    let plugs = Plugs.plugs(for: .text)
    #expect(plugs.map(\.kind) == [.value])
    #expect(plugs[0].bindingTypes == [.text, .integer, .float, .boolean])
  }

  @Test func listValuesAreManual() {
    #expect(Plugs.plugs(for: .list).first { $0.kind == .value }?.isManual == true)
    #expect(Plugs.plugs(for: .textField).first { $0.kind == .value }?.isManual == false)
  }

  @Test func aSpacerHasNoPlugs() {
    #expect(Plugs.plugs(for: .spacer).isEmpty)
  }

  @Test func aMenuItemOnlySends() {
    #expect(Plugs.menuItem.map(\.kind) == [.sends])
  }

  @Test func aPopupNeedsAStringField() {
    let popup = Plugs.plugs(for: .popupMenu)[0]
    #expect(!Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A"), on: popup))
    #expect(
      Plugs.accepts(
        ActionDefinition(id: "a", cppTypeName: "A", cppFields: [CppField(name: "t", cppType: "std::string")]),
        on: popup))
  }

  @Test func aButtonAcceptsAnyAction() {
    #expect(Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A"), on: Plugs.plugs(for: .button)[0]))
  }

  @Test func aDatePickerNeedsThreeInts() {
    let picker = Plugs.plugs(for: .datePicker)[0]
    let two = ActionDefinition(
      id: "a", cppTypeName: "A",
      cppFields: [CppField(name: "y", cppType: "int"), CppField(name: "m", cppType: "int")])
    var three = two
    three.cppFields.append(CppField(name: "d", cppType: "int"))
    #expect(!Plugs.accepts(two, on: picker))
    #expect(Plugs.accepts(three, on: picker))
  }

  @Test func aTabBarTakesAnIntOrAString() {
    let tabs = Plugs.plugs(for: .tabView)[0]
    #expect(Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A", cppFields: [CppField(name: "i", cppType: "int")]), on: tabs))
    #expect(!Plugs.accepts(ActionDefinition(id: "a", cppTypeName: "A", cppFields: [CppField(name: "b", cppType: "bool")]), on: tabs))
  }

  @Test func anActionWithoutACppTypeIsNeverAccepted() {
    #expect(!Plugs.accepts(ActionDefinition(id: "a"), on: Plugs.plugs(for: .button)[0]))
  }
}
