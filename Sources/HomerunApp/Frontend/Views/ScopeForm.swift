import HomerunCore
import SwiftUI

/// What this Mac serves: an organisation through a runner group, or picked repositories. Offers
/// the accounts, runner groups and repositories the agent's GitHub access can see; typing stays
/// possible when it cannot list them. Saving starts serving; a first setup also starts building
/// the default image.
struct ScopeForm: View {
    @Environment(AppModel.self) private var model
    @State private var draft: ScopeDraft
    @State private var accounts: [AccountChoice]?
    @State private var groups: Choices<RunnerGroupFacts> = .idle
    @State private var repositories: Choices<RepositoryChoice> = .idle
    @State private var owner = ""
    @State private var typingOrganization = false

    init(initial: ScopeDraft) {
        _draft = State(initialValue: initial)
        _owner = State(initialValue: initial.repositoryList.first.map { String($0.split(separator: "/")[0]) } ?? "")
    }

    private var organizations: [AccountChoice] { accounts?.filter(\.isOrganization) ?? [] }
    private var organizationName: String { draft.organization.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Serve", selection: $draft.kind) {
                Text("An organisation").tag(ScopeDraft.Kind.organization)
                Text("Repositories").tag(ScopeDraft.Kind.repositories)
            }
            .pickerStyle(.segmented)

            switch draft.kind {
            case .organization: organizationFields
            case .repositories: repositoryFields
            }

            Label(ScopeDraft.safetyText, systemImage: "lock.shield")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let problem = draft.problem {
                    Text(problem).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Save and serve") { model.apply(draft) }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.problem != nil || model.working)
            }
        }
        .textFieldStyle(.roundedBorder)
        .task {
            accounts = await model.accountChoices()
            if draft.organization.isEmpty, let first = organizations.first { draft.organization = first.login }
            if owner.isEmpty, let first = accounts?.first { owner = first.login }
        }
    }

    // MARK: Organisation

    @ViewBuilder private var organizationFields: some View {
        if organizations.isEmpty || typingOrganization {
            HStack {
                TextField("Organisation", text: $draft.organization, prompt: Text("NVMNovem"))
                if !organizations.isEmpty { Button("Pick") { typingOrganization = false } }
            }
        } else {
            Picker("Organisation", selection: $draft.organization) {
                ForEach(organizations, id: \.login) { Text($0.login).tag($0.login) }
                if !organizations.contains(where: { $0.login == draft.organization }) && !draft.organization.isEmpty {
                    Text(draft.organization).tag(draft.organization)
                }
            }
            Button("Another organisation…") { typingOrganization = true }
                .buttonStyle(.link)
                .font(.caption)
        }

        runnerGroupField
            .task(id: organizationName) { await loadGroups() }
    }

    @ViewBuilder private var runnerGroupField: some View {
        switch groups {
        case .idle, .loading:
            HStack {
                TextField("Runner group id", text: $draft.runnerGroup, prompt: Text("3"))
                if case .loading = groups { ProgressView().controlSize(.small) }
            }
        case let .failed(reason):
            TextField("Runner group id", text: $draft.runnerGroup, prompt: Text("3"))
            Text("The runner groups could not be listed (\(reason)). Enter the id: the number at the end of the group's address under the organisation's Settings, Actions, Runner groups.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case let .loaded(all):
            let usable = all.filter { !$0.allowsPublicRepositories }
            let refused = all.filter(\.allowsPublicRepositories)
            if usable.isEmpty {
                Text("Every runner group of \(organizationName) allows public repositories, so Homerun cannot use one. Create a group limited to private repositories, or untick \u{201C}Allow public repositories\u{201D} on one, then check again.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("Runner group", selection: $draft.runnerGroup) {
                    ForEach(usable, id: \.id) { Text($0.name).tag(String($0.id)) }
                }
            }
            if !refused.isEmpty {
                Text("Not offered because they allow public repositories: \(refused.map(\.name).joined(separator: ", ")).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let url = URL(string: "https://github.com/organizations/\(organizationName)/settings/actions/runner-groups") {
                    Link("Runner groups on GitHub", destination: url).font(.caption)
                }
                Button("Check again") { Task { await loadGroups() } }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    private func loadGroups() async {
        let organization = organizationName
        guard !organization.isEmpty, !organization.contains("/"), !organization.contains(" ") else { groups = .idle; return }
        groups = .loading
        do {
            // A typed name settles first.
            try await Task.sleep(for: .milliseconds(400))
            let all = try await model.runnerGroupChoices(organization)
            guard organization == organizationName else { return }
            groups = .loaded(all)
            let usable = all.filter { !$0.allowsPublicRepositories }
            if !usable.contains(where: { String($0.id) == draft.runnerGroup }) {
                draft.runnerGroup = usable.first.map { String($0.id) } ?? ""
            }
        } catch is CancellationError {
        } catch {
            groups = .failed(Self.short(error))
        }
    }

    // MARK: Repositories

    @ViewBuilder private var repositoryFields: some View {
        if let accounts, !accounts.isEmpty {
            Picker("Account", selection: $owner) {
                ForEach(accounts, id: \.login) { Text($0.login).tag($0.login) }
            }
            .task(id: owner) { await loadRepositories() }
            switch repositories {
            case .idle: EmptyView()
            case .loading: ProgressView().controlSize(.small)
            case let .failed(reason):
                Text("The repositories could not be listed (\(reason)).").font(.caption).foregroundStyle(.secondary)
            case let .loaded(list):
                if list.isEmpty {
                    Text("Homerun cannot see any repository of \(owner).").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(list, id: \.fullName) { repository in
                                Toggle(isOn: binding(for: repository)) {
                                    HStack(spacing: 6) {
                                        Text(repository.fullName)
                                        if !repository.isPrivate { Text("public, not offered").foregroundStyle(.secondary) }
                                    }
                                }
                                .disabled(!repository.isPrivate)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }
            }
            DisclosureGroup("Edit as text") { repositoryText }
        } else {
            repositoryText
        }
        Text("Homerun checks them for queued jobs every 20 seconds and starts a runner per job.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var repositoryText: some View {
        VStack(alignment: .leading) {
            Text("Repositories, one OWNER/NAME per line")
            TextEditor(text: $draft.repositories)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 70)
                .border(.separator)
        }
    }

    private func binding(for repository: RepositoryChoice) -> Binding<Bool> {
        Binding {
            draft.repositoryList.contains { $0.lowercased() == repository.fullName.lowercased() }
        } set: { on in
            var list = draft.repositoryList.filter { $0.lowercased() != repository.fullName.lowercased() }
            if on { list.append(repository.fullName) }
            draft.repositories = list.joined(separator: "\n")
        }
    }

    private func loadRepositories() async {
        guard !owner.isEmpty else { repositories = .idle; return }
        repositories = .loading
        do {
            repositories = .loaded(try await model.repositoryChoices(owner))
        } catch is CancellationError {
        } catch {
            repositories = .failed(Self.short(error))
        }
    }

    private static func short(_ error: any Error) -> String {
        let text = "\(error)"
        return text.count > 160 ? String(text.prefix(160)) + "…" : text
    }
}

/// A list that loads from the agent.
enum Choices<Item: Sendable & Equatable>: Equatable {
    case idle, loading
    case loaded([Item])
    case failed(String)
}
