import BeigeModels
import Foundation
import ViewEditor

/// One thing a connection drop can do: the canvas noodle, a plug circle's
/// drag or click, all end in a list of these. One applies at once; several
/// pop up a menu; none refuses the drop.
struct ConnectionChoice: Equatable, Sendable {
  let title: String
  let kind: Kind

  enum Kind: Equatable, Sendable {
    case connect(ConnectionSource, PlugKind, ConnectionTarget)
    case twoWay(ConnectionSource, bindingId: String)
    case newAction(ConnectionSource, PlugKind)
  }

  /// The reducer action that makes the choice.
  var action: BeigeFeature.Action {
    switch kind {
    case let .connect(source, plug, target): .connect(source, plug, target)
    case let .twoWay(source, bindingId): .connectTwoWay(source, bindingId: bindingId)
    case let .newAction(source, plug): .newActionFromPlug(source, plug)
    }
  }
}

extension ConnectionDragPayload {
  /// The control the drag started from.
  var source: ConnectionSource? {
    if let windowId, let viewId { return .view(windowId: windowId, viewId: viewId) }
    if let menuId, let itemId { return .menuItem(menuId: menuId, itemId: itemId) }
    return nil
  }
}

extension BeigeFeature.State {
  /// What dropping a connection drag on an outline row offers.
  ///
  /// On a state field or action row, only the choices for that item. On the
  /// Store or one of its groups, every compatible item, then "New Action…"
  /// when the document owns the schema. A canvas drag (no plug) means
  /// Value for a state field and Sends for an action; an editable control
  /// dropped on a state field is also offered the two-way connection.
  func connectionChoices(for payload: ConnectionDragPayload, droppedOn selection: DocumentSelection)
    -> [ConnectionChoice]
  {
    guard let source = payload.source else { return [] }
    let available = Set(plugs(of: source).map(\.kind))
    let plugs: [PlugKind] = (payload.plug.map { [$0] } ?? [.value, .sends]).filter(available.contains)

    func targets(_ plug: PlugKind) -> [ConnectionTarget] {
      plugs.contains(plug) ? compatibleTargets(for: source, plug: plug) : []
    }
    func valueChoices(_ bindingIds: [String]) -> [ConnectionChoice] {
      let twoWay =
        payload.plug == nil && schemaOwner == .document && available.contains(.editsSend)
      return bindingIds.flatMap { id -> [ConnectionChoice] in
        let one = ConnectionChoice(title: "Value ← \(id)", kind: .connect(source, .value, .stateField(bindingId: id)))
        guard twoWay else { return [one] }
        return [one, ConnectionChoice(title: "Value ↔ \(id) (two-way)", kind: .twoWay(source, bindingId: id))]
      }
    }
    func actionChoices(_ targets: [ConnectionTarget], plug: PlugKind) -> [ConnectionChoice] {
      targets.map { target in
        ConnectionChoice(
          title: "\(plug.title) → \(displayName(of: target))", kind: .connect(source, plug, target))
      }
    }
    let stateFields = targets(.value).compactMap { target -> String? in
      if case let .stateField(id) = target { id } else { nil }
    }
    let sendPlugs = plugs.filter { $0 != .value }

    switch selection {
    case let .storeStateField(id):
      return valueChoices(stateFields.filter { $0 == id })
    case let .storeAction(id):
      return sendPlugs.flatMap { plug in actionChoices(targets(plug).filter { $0 == .action(id: id) }, plug: plug) }
    case let .storeBuiltin(builtin):
      return sendPlugs.flatMap { plug in actionChoices(targets(plug).filter { $0 == .builtin(builtin) }, plug: plug) }
    case .store, .storeGroup:
      let group: StoreGroup? = if case let .storeGroup(group) = selection { group } else { nil }
      var choices: [ConnectionChoice] = []
      if group == nil || group == .state {
        choices += valueChoices(stateFields)
      }
      for plug in sendPlugs {
        let all = targets(plug)
        let actions = all.filter { if case .action = $0 { true } else { false } }
        let builtins = all.filter { if case .builtin = $0 { true } else { false } }
        if group == nil || group == .actions { choices += actionChoices(actions, plug: plug) }
        if group == nil || group == .builtins { choices += actionChoices(builtins, plug: plug) }
      }
      if group == nil || group == .actions, schemaOwner == .document,
        let plug = sendPlugs.first(where: { !isPlugDisabled(source, $0) })
      {
        choices.append(ConnectionChoice(title: "New Action…", kind: .newAction(source, plug)))
      }
      return choices
    default:
      return []
    }
  }
}
