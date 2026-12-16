import AppKit
import HomerunCore
import SwiftUI

/// The smoke job (M2.5): add a tiny workflow to one repository through GitHub's own "new file"
/// page, then watch this Mac run it and show the result.
struct SmokeTestSection: View {
    @Environment(AppModel.self) private var model
    let scope: RunnerScope

    @State private var choices: Choices<RepositoryChoice> = .idle
    @AppStorage("smokeTest.repository") private var repository = ""
    @AppStorage("smokeTest.startedAt") private var startedAt: Double = 0

    private var since: Date? { startedAt > 0 ? Date(timeIntervalSince1970: startedAt) : nil }

    var body: some View {
        Section("Test job") {
            Text("Add a small workflow to one private repository and watch this Mac run it. GitHub shows you the file before you commit it; Homerun writes nothing itself.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            switch choices {
            case .idle, .loading:
                ProgressView().controlSize(.small)
            case let .failed(reason):
                Text("The repositories could not be listed (\(reason)).").font(.caption).foregroundStyle(.secondary)
            case let .loaded(list):
                if list.isEmpty {
                    Text("No private repository to test with.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Repository", selection: $repository) {
                        ForEach(list, id: \.fullName) { Text($0.fullName).tag($0.fullName) }
                    }
                    HStack {
                        Button("Add the test workflow on GitHub…") { open(list) }
                            .buttonStyle(.borderedProminent)
                            .disabled(repository.isEmpty)
                        if let url = SmokeTest.workflowURL(repository: repository), since != nil {
                            Link("Run it again", destination: url).font(.caption)
                        }
                    }
                    if case .organization = scope {
                        Text("The repository must be allowed to use this Mac's runner group.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let since { progress(since) }
        }
        .task(id: scope) { await load() }
    }

    @ViewBuilder private func progress(_ since: Date) -> some View {
        switch SmokeTest.progress(in: model.status, repository: repository, since: since) {
        case .waiting:
            Label("Waiting for the test job. Commit the file on GitHub; the job starts within a minute.", systemImage: "hourglass")
        case let .running(runner):
            Label("Running on \(runner.name)…", systemImage: "play.circle.fill")
                .foregroundStyle(Color.homerun)
        case let .finished(job):
            HStack {
                if job.succeeded {
                    Label("The test job passed. This Mac runs your jobs.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("The test job ended: \(job.result). The run on GitHub shows the failing step.", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.red)
                }
                Spacer()
                if let url = job.details?.runURL { Link("Open the run", destination: url) }
            }
        }
    }

    private func open(_ list: [RepositoryChoice]) {
        let branch = list.first { $0.fullName == repository }?.defaultBranch ?? "main"
        guard let url = SmokeTest.newFileURL(repository: repository, branch: branch) else { return }
        startedAt = Date().timeIntervalSince1970
        NSWorkspace.shared.open(url)
    }

    private func load() async {
        choices = .loading
        let owners: [String]
        switch scope {
        case let .organization(name, _): owners = [name]
        case let .repositories(list): owners = Array(Set(list.compactMap { $0.split(separator: "/").first.map(String.init) })).sorted()
        }
        var found: [RepositoryChoice] = []
        var failure: String?
        for owner in owners {
            do { found += try await model.repositoryChoices(owner) } catch { failure = "\(error)" }
        }
        if case let .repositories(list) = scope {
            // Only the served ones; when they cannot be listed, offer them as typed (branch main).
            let wanted = Set(list.map { $0.lowercased() })
            found = found.filter { wanted.contains($0.fullName.lowercased()) }
            if found.isEmpty { found = list.map { RepositoryChoice(fullName: $0, isPrivate: true) }; failure = nil }
        }
        found = found.filter(\.isPrivate)
        if found.isEmpty, let failure {
            choices = .failed(failure.count > 160 ? String(failure.prefix(160)) + "…" : failure)
            return
        }
        choices = .loaded(found)
        if !found.contains(where: { $0.fullName == repository }) { repository = found.first?.fullName ?? "" }
    }
}
