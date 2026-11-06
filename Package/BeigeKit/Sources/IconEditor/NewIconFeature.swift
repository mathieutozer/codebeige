import BeigeModels
import ClassicIcons
import ComposableArchitecture
import Foundation

/// The New Icon sheet: start from a template or a blank canvas.
@Reducer
public struct NewIconFeature {
  @ObservableState
  public struct State: Equatable {
    public var resourceID: Int
    public var name: String
    public var role: Role
    public var documentType = "TEXT"
    /// Nil for a blank canvas.
    public var template: IconTemplate? = .folder
    public var options = IconTemplate.Options()

    public init(resourceID: Int, name: String, role: Role) {
      self.resourceID = resourceID
      self.name = name
      self.role = role
      if role == .application {
        template = .application
      }
    }

    public var fileType: String? {
      switch role {
      case .none: nil
      case .application: "APPL"
      case .document: documentType.count == 4 ? documentType : nil
      }
    }

    public var icon: IconDefinition {
      let name = self.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled Icon" : self.name
      guard let template else { return .blank(name: name, resourceID: resourceID, fileType: fileType) }
      return .fromTemplate(template, options: options, name: name, resourceID: resourceID, fileType: fileType)
    }
  }

  /// What the Finder uses the icon for.
  public enum Role: String, CaseIterable, Equatable, Sendable {
    case none, application, document

    public var title: String {
      switch self {
      case .none: "Just a resource"
      case .application: "The app's icon"
      case .document: "A document type"
      }
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case templateSelected(IconTemplate?)
    case cancelTapped
    case createTapped
    case delegate(Delegate)

    @CasePathable
    public enum Delegate {
      case create(IconDefinition)
    }
  }

  @Dependency(\.dismiss) var dismiss

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none
      case .templateSelected(let template):
        state.template = template
        if let template, state.name == "Untitled Icon" || IconTemplate.allCases.map(\.title).contains(state.name) {
          state.name = template.title
        }
        return .none
      case .cancelTapped:
        return .run { [dismiss] _ in await dismiss() }
      case .createTapped:
        return .send(.delegate(.create(state.icon)))
      case .delegate:
        return .none
      }
    }
  }
}
