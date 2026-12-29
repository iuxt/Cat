import SwiftUI

/// Short actions finish without a window flashing. Each longer operation
/// dismisses only its own progress window, including when the work throws.
@MainActor @Observable
final class FileActionActivity {
    private var finished = false

    static func perform<Result>(_ work: @MainActor () async throws -> Result) async rethrows -> Result {
        let activity = FileActionActivity()
        let pending = Task {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !activity.finished else { return }
            ToolWindowRequests.shared.show(activate: false) { close in
                ProgressWindow(activity: activity, close: close)
            }
        }
        defer {
            pending.cancel()
            activity.finished = true
        }
        return try await work()
    }

    private struct ProgressWindow: View {
        let activity: FileActionActivity
        let close: () -> Void

        var body: some View {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(appLocalized: "Working on files…").font(.callout.weight(.medium))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .fixedSize()
            .navigationTitle(Text(appLocalized: "Working on files…"))
            .windowMinimizeBehavior(.disabled)
            .windowResizeBehavior(.disabled)
            .onChange(of: activity.finished, initial: true) {
                if activity.finished { close() }
            }
        }
    }
}
