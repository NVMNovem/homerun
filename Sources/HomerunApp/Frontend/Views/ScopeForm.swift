import HomerunCore
import SwiftUI

/// What this Mac serves: an organisation through a runner group, or picked repositories. Saving
/// starts serving; a first setup also starts building the default image.
struct ScopeForm: View {
    @Environment(AppModel.self) private var model
    @State private var draft: ScopeDraft

    init(initial: ScopeDraft) {
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Serve", selection: $draft.kind) {
                Text("An organisation").tag(ScopeDraft.Kind.organization)
                Text("Repositories").tag(ScopeDraft.Kind.repositories)
            }
            .pickerStyle(.segmented)

            switch draft.kind {
            case .organization:
                TextField("Organisation", text: $draft.organization, prompt: Text("NVMNovem"))
                TextField("Runner group id", text: $draft.runnerGroup, prompt: Text("3"))
                Text("Make a runner group under the organisation's Settings, Actions, Runner groups, limited to private repositories. Its id is the number at the end of its address. This Mac keeps warm runners in it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .repositories:
                Text("Repositories, one OWNER/NAME per line")
                TextEditor(text: $draft.repositories)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 70)
                    .border(.separator)
                Text("Homerun checks them for queued jobs every 20 seconds and starts a runner per job.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
    }
}
