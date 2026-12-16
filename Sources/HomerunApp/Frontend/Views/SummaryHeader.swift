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

/// One runner. Busy: the job's repository, workflow and job, branch or pull request, how long
/// the job runs and a link to the run on GitHub. Otherwise its state, environment and target.
struct RunnerRow: View {
    let runner: RunnerSnapshot

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: runner.state.symbolName)
                .foregroundStyle(runner.state == .busy ? Color.homerun : Color.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                if let details = runner.details {
                    Text(details.repository).font(.callout.weight(.semibold))
                    Text(JobText.workflowAndJob(details.workflow, runner.job)).font(.callout)
                    Text(([details.source, runner.environment] as [String?]).compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(runner.job.map { "Running \u{201C}\($0)\u{201D}" } ?? runner.state.title).font(.callout)
                    Text("\(runner.environment) · \(runner.target)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(runner.jobStartedAt ?? runner.startedAt, style: .relative)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let url = runner.details?.runURL {
                    Link(destination: url) { Label("GitHub", systemImage: "arrow.up.right.square") }
                        .font(.caption)
                        .help("Open this run on GitHub")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A job this Mac finished: its result, repository and job, and a link to the run.
struct FinishedJobRow: View {
    let job: FinishedJob

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: job.succeeded ? "checkmark.circle.fill" : job.result.lowercased() == "failed"
                  ? "xmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(job.succeeded ? Color.green : job.result.lowercased() == "failed" ? Color.red : Color.secondary)
                .help(job.result)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(job.details?.repository ?? job.job).font(.callout.weight(.semibold))
                if job.details != nil {
                    Text(JobText.workflowAndJob(job.details?.workflow, job.job)).font(.callout)
                }
                Text(([job.details?.source, job.result, job.environment] as [String?]).compactMap { $0 }
                        .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(job.finishedAt, style: .relative)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let url = job.details?.runURL {
                    Link(destination: url) { Label("GitHub", systemImage: "arrow.up.right.square") }
                        .font(.caption)
                        .help("Open this run on GitHub")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

enum JobText {
    /// "CI › build", or just the one that is known.
    static func workflowAndJob(_ workflow: String?, _ job: String?) -> String {
        [workflow, job].compactMap { $0 }.joined(separator: " \u{203A} ")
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
