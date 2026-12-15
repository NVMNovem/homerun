import HomerunCore
import SwiftUI

/// What this Mac is doing, what needs attention, and the doctor's checks.
struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                HStack {
                    SummaryHeader(summary: model.summary)
                    Spacer()
                    if model.configuration != nil, model.status != nil { ServeControls() }
                }
                .padding(.vertical, 6)
            }

            if let status = model.status, status.budgetBytes > 0 {
                Section("Memory for jobs") {
                    Gauge(value: Double(status.usedBytes), in: 0...Double(status.budgetBytes)) {
                        Text("\(gigabytes(status.usedBytes)) of \(gigabytes(status.budgetBytes))")
                    }
                    Text("This Mac keeps \(gigabytes(model.budget.reserveBytes)) for itself. A job starts only when its VM fits in what is left.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let warnings = model.status?.warnings, !warnings.isEmpty {
                Section("Warnings") {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
            }

            Section("Checks") {
                ForEach(model.checks, id: \.name) { check in
                    LabeledContent {
                        Text(check.detail)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    } label: {
                        Label(check.name, systemImage: check.outcome.symbolName)
                            .foregroundStyle(check.outcome.color)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension DoctorCheck.Outcome {
    var symbolName: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .ok: .green
        case .warning: .orange
        case .failure: .red
        }
    }
}
