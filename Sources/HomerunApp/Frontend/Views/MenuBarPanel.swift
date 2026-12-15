import AppKit
import HomerunCore
import SwiftUI

/// The menu bar extra's panel: the summary, running jobs, and the few actions that make sense
/// without the window.
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SummaryHeader(summary: model.summary, compact: true)

            if let runners = model.status?.runners, !runners.isEmpty {
                Divider()
                ForEach(runners.prefix(6), id: \.name) { runner in
                    RunnerRow(runner: runner)
                }
                if runners.count > 6 {
                    Text("and \(runners.count - 6) more").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let warnings = model.status?.warnings, !warnings.isEmpty {
                Divider()
                ForEach(warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Divider()
            HStack {
                if model.configuration != nil, model.status != nil {
                    ServeControls()
                }
                Spacer()
                Button("Open Homerun") {
                    model.section = AppSection.destination(for: model.summary)
                    openWindow(id: MainWindow.id)
                    DockIcon.show()
                }
                .keyboardShortcut("o")
            }
            HStack {
                Text("Quitting keeps the agent serving.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}
