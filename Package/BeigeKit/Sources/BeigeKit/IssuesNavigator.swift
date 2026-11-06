import DesignSystem
import SwiftUI

/// Switches the sidebar between the project outline and the issues list.
struct NavigatorTabs: View {
  @Binding var selection: NavigatorTab
  let issueCounts: BuildIssueCounts

  var body: some View {
    HStack(spacing: 2) {
      tab(.project, symbol: "list.bullet.indent", help: "Project")
      tab(.issues, symbol: "exclamationmark.triangle", help: issueHelp)
    }
    .padding(3)
    .glassEffect(.regular, in: .capsule)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
  }

  private var issueHelp: String {
    issueCounts.total == 0 ? "Issues" : "Issues: \(issueCounts.errors) errors, \(issueCounts.warnings) warnings"
  }

  private func tab(_ tab: NavigatorTab, symbol: String, help: String) -> some View {
    Button {
      selection = tab
    } label: {
      HStack(spacing: 4) {
        Image(systemName: symbol)
        if tab == .issues, issueCounts.total > 0 {
          Text("\(issueCounts.total)")
            .font(.caption.monospacedDigit())
        }
      }
      .foregroundStyle(selection == tab ? Color.primary : .secondary)
      .padding(.horizontal, 10)
      .frame(height: 26)
      .background(selection == tab ? Color.primary.opacity(0.1) : .clear, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .help(help)
  }
}

/// Build and project issues, grouped by where they are, like Xcode's Issue navigator.
struct IssuesNavigator: View {
  let issues: [ProjectIssue]
  let filterText: String
  let isBuilding: Bool
  let onSelect: (ProjectIssue) -> Void

  @State private var selectedID: ProjectIssue.ID?
  @Environment(\.design) var ds

  private struct Group: Identifiable {
    let title: String
    let symbol: String
    let issues: [ProjectIssue]
    var id: String { title }
  }

  private var groups: [Group] {
    let query = filterText.trimmingCharacters(in: .whitespaces)
    let shown = query.isEmpty
      ? issues
      : issues.filter {
        $0.message.localizedCaseInsensitiveContains(query) || $0.group.localizedCaseInsensitiveContains(query)
          || ($0.detail ?? "").localizedCaseInsensitiveContains(query)
      }
    var order: [String] = []
    var byGroup: [String: [ProjectIssue]] = [:]
    for issue in shown {
      if byGroup[issue.group] == nil { order.append(issue.group) }
      byGroup[issue.group, default: []].append(issue)
    }
    return order.map { title in
      let members = byGroup[title] ?? []
      // Errors first within a group.
      return Group(
        title: title, symbol: members.first?.groupSymbol ?? "doc",
        issues: members.filter { $0.severity == .error } + members.filter { $0.severity == .warning }
      )
    }
  }

  var body: some View {
    if issues.isEmpty {
      ContentUnavailableView(
        isBuilding ? "Building…" : "No Issues",
        systemImage: isBuilding ? "hammer" : "checkmark.circle",
        description: Text(isBuilding ? "Issues from this build will appear here." : "Problems from the last build and the project appear here.")
      )
    } else {
      List(selection: $selectedID) {
        ForEach(groups) { group in
          Section {
            ForEach(group.issues) { issue in
              row(issue).tag(issue.id)
            }
          } header: {
            HStack(spacing: 6) {
              Image(systemName: group.symbol)
              Text(group.title).lineLimit(1)
              Text(group.issues.count == 1 ? "1 issue" : "\(group.issues.count) issues")
                .foregroundStyle(.tertiary)
            }
          }
        }
      }
      .listStyle(.sidebar)
      .onChange(of: selectedID) { _, id in
        if let issue = issues.first(where: { $0.id == id }) { onSelect(issue) }
      }
    }
  }

  private func row(_ issue: ProjectIssue) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: issue.severity == .error ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
        .symbolRenderingMode(issue.severity == .error ? .palette : .multicolor)
        .foregroundStyle(.white, .red)
      VStack(alignment: .leading, spacing: 1) {
        Text(issue.message)
          .lineLimit(3)
        if let detail = issue.detail {
          Text(detail)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .padding(.vertical, 2)
    .help(issue.message)
  }
}
