import BeigeModels
import Foundation
import Omnibox

/// The "Insert Component" omnibox: every ``ViewType``, grouped into
/// Containers and Components, filtered by name, raw value or description.
public enum ComponentOmnibox {
  public static let placeholder = "Insert a component"

  /// Shows the omnibox browsing every component.
  public static func present(_ omnibox: inout OmniboxFeature.State) {
    omnibox.present(emptyQuerySections: sections(matching: ""), placeholder: placeholder)
  }

  public static func sections(matching query: String) -> [OmniboxSection] {
    let query = query.trimmingCharacters(in: .whitespaces).lowercased()
    let matched = ViewType.allCases.filter { type in
      query.isEmpty
        || type.displayName.lowercased().contains(query)
        || type.rawValue.lowercased().contains(query)
        || type.description.lowercased().contains(query)
    }
    let containers = matched.filter(\.isContainer).map(item)
    let components = matched.filter { !$0.isContainer }.map(item)
    return [
      OmniboxSection(name: "Containers", items: containers),
      OmniboxSection(name: "Components", items: components),
    ]
    .filter { !$0.items.isEmpty }
  }

  /// The view type a chosen row stands for.
  public static func viewType(for item: OmniboxItem) -> ViewType? {
    ViewType(rawValue: item.id)
  }

  private static func item(_ type: ViewType) -> OmniboxItem {
    OmniboxItem(
      id: type.rawValue,
      title: type.displayName,
      subtitle: type.description,
      icon: .system(type.systemImage),
      section: type.isContainer ? "Containers" : "Components",
      score: 0
    )
  }
}
