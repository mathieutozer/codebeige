import SwiftUI

// MARK: - Build Issues

struct BuildIssueCounts: Equatable {
  var errors = 0
  var warnings = 0

  var total: Int { errors + warnings }
}

extension DeploymentTarget {
  var systemImage: String {
    switch self {
    case .emulator: "display"
    case .realMac: "desktopcomputer"
    }
  }
}

// MARK: - App Icon

/// Blue rounded-square app glyph used in the activity view and scheme menu.
struct ToolbarAppIcon: View {
  let size: CGFloat

  var body: some View {
    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
      .fill(
        LinearGradient(
          colors: [Color(red: 0.29, green: 0.64, blue: 1), Color(red: 0.04, green: 0.38, blue: 0.88)],
          startPoint: .top,
          endPoint: .bottom
        )
      )
      .frame(width: size, height: size)
      .overlay {
        Image(systemName: "macwindow")
          .font(.system(size: size * 0.55, weight: .medium))
          .foregroundStyle(.white)
      }
  }
}

// MARK: - Activity View

/// Xcode-style activity area: app icon, name, and the latest build status.
/// While building, the icon wears a ring that fills as CMake counts up, and
/// the subtitle names the step. Clicking it shows or hides the build log.
struct ToolbarActivityView: View {
  let appName: String
  let status: BuildStatus
  let lastBuildDate: Date?
  let targetName: String
  var progress = BuildProgress()
  var runningOn: String?
  var onTap: () -> Void = {}

  var body: some View {
    HStack(spacing: 9) {
      ZStack {
        if status.isActive {
          BuildProgressRing(fraction: progress.fraction)
            .frame(width: 26, height: 26)
          ToolbarAppIcon(size: 16)
        } else {
          ToolbarAppIcon(size: 26)
            .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
        }
      }
      .frame(width: 26, height: 26)
      .animation(.easeInOut(duration: 0.2), value: status.isActive)

      VStack(alignment: .leading, spacing: 1) {
        Text(appName.isEmpty ? "Untitled" : appName)
          .font(.system(size: 13, weight: .semibold))
        Text(statusText)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .monospacedDigit()
          .contentTransition(.numericText())
      }
      .lineLimit(1)
      .truncationMode(.tail)
    }
    .contentShape(Rectangle())
    .onTapGesture(perform: onTap)
    .help("\(statusText). Click to show or hide the build log.")
    // A fixed width: toolbar items can't overflow, so a status that grows
    // with each build would otherwise make the window grow too (twice over,
    // since the centered scheme item has to stay centered). The part the
    // text doesn't use moves the window, as the rest of the toolbar does.
    .frame(width: 230, alignment: .leading)
    .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
    .padding(.horizontal, 4)
  }

  private var statusText: String {
    switch status {
    case .idle:
      if let lastBuildDate { return "Ready · \(timestamp(lastBuildDate))" }
      return "Ready"
    case .building:
      // The count first, so a long file name can't push it out of view.
      if let fraction = progress.fraction { return "\(Int(fraction * 100))% · \(progress.stage)" }
      return "Building · \(progress.stage)"
    case .cleaning:
      return "Cleaning \(appName)…"
    case .running:
      return "Running \(appName) on \(targetName)"
    case .succeeded:
      if let runningOn { return "Running on \(runningOn)" }
      return "Build Succeeded · \(timestamp(lastBuildDate ?? Date()))"
    case .failed:
      return "Build Failed · \(timestamp(lastBuildDate ?? Date()))"
    }
  }

  private func timestamp(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    return Calendar.current.isDateInToday(date) ? "Today at \(time)" : "\(date.formatted(date: .abbreviated, time: .omitted)) at \(time)"
  }
}

/// A thin ring: filled to `fraction`, or spinning while there's no count yet.
struct BuildProgressRing: View {
  let fraction: Double?
  @State private var spinning = false

  var body: some View {
    ZStack {
      Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
      if let fraction {
        Circle()
          .trim(from: 0, to: max(0.02, fraction))
          .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .animation(.easeOut(duration: 0.3), value: fraction)
      } else {
        Circle()
          .trim(from: 0, to: 0.25)
          .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(spinning ? 270 : -90))
          .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
          .onAppear { spinning = true }
      }
    }
  }
}
