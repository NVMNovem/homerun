import HomerunCore
import SwiftUI

/// The summary's symbol, title and detail, coloured by its tone.
struct SummaryHeader: View {
    let summary: StatusSummary
    var compact = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: summary.symbolName)
                .font(compact ? .title2 : .largeTitle)
                .foregroundStyle(summary.tone.color)
                .frame(width: compact ? 28 : 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .font(compact ? .headline : .title2.bold())
                if let detail = summary.detail {
                    Text(detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

extension StatusSummary.Tone {
    var color: Color {
        switch self {
        case .idle: .green
        case .working: .homerun
        case .off: .secondary
        case .attention: .orange
        }
    }
}

/// One runner: its state, environment, target and how long it has existed.
struct RunnerRow: View {
    let runner: RunnerSnapshot

    var body: some View {
        HStack {
            Image(systemName: runner.state.symbolName)
                .foregroundStyle(runner.state == .busy ? Color.homerun : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(runner.job.map { "Running \u{201C}\($0)\u{201D}" } ?? runner.state.title).font(.callout)
                Text("\(runner.environment) · \(runner.target)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(runner.startedAt, style: .relative)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

extension RunnerState {
    var title: String {
        switch self {
        case .starting: "Starting"
        case .waiting: "Waiting for a job"
        case .busy: "Running a job"
        case .stopping: "Stopping"
        }
    }

    var symbolName: String {
        switch self {
        case .starting: "arrow.up.circle"
        case .waiting: "hourglass"
        case .busy: "play.circle.fill"
        case .stopping: "stop.circle"
        }
    }
}

/// Start, or pause (running jobs finish) and stop now.
struct ServeControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.status?.serving == true {
            Menu("Pause") {
                Button("Pause after running jobs") { model.stopServing(drain: true) }
                Button("Stop now (running jobs fail)") { model.stopServing(drain: false) }
            } primaryAction: {
                model.stopServing(drain: true)
            }
            .fixedSize()
            .disabled(model.working)
        } else {
            Button("Start serving") { model.startServing() }
                .disabled(model.working)
        }
    }
}

/// The last failed action, under the content.
struct ErrorBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let error = model.lastError {
            HStack(alignment: .top) {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                Text(error).textSelection(.enabled)
                Spacer()
                Button("Dismiss") { model.lastError = nil }
            }
            .padding(10)
            .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .padding()
        }
    }
}
