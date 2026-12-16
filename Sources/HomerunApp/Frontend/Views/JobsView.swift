import HomerunCore
import SwiftUI

/// The runners this Mac has now, and the console output of the selected one (or the agent's log).
struct JobsView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: String?
    @State private var log = ""

    private var runners: [RunnerSnapshot] { model.status?.runners ?? [] }
    private var recent: [FinishedJob] { model.status?.recentJobs ?? [] }

    var body: some View {
        VSplitView {
            Group {
                if runners.isEmpty && recent.isEmpty {
                    ContentUnavailableView("No runners right now", systemImage: "baseball.diamond.bases",
                                           description: Text(model.summary.detail ?? model.summary.title))
                } else {
                    List(selection: $selected) {
                        Section("Now") {
                            if runners.isEmpty {
                                Text(model.summary.detail ?? model.summary.title).foregroundStyle(.secondary)
                            }
                            ForEach(runners, id: \.name) { runner in
                                RunnerRow(runner: runner).tag(runner.name)
                            }
                        }
                        if !recent.isEmpty {
                            Section("Recent jobs") {
                                ForEach(Array(recent.enumerated()), id: \.offset) { _, job in
                                    FinishedJobRow(job: job).selectionDisabled()
                                }
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 140)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(selected.map { "Console of \($0)" } ?? "Agent log").font(.headline)
                    Spacer()
                    if selected != nil { Button("Show agent log") { selected = nil } }
                }
                ScrollView {
                    Text(log.isEmpty ? "Nothing yet." : log)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
            }
            .padding()
            .frame(minHeight: 160)
        }
        .task(id: selected) {
            while !Task.isCancelled {
                log = await model.logs(runner: selected)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
