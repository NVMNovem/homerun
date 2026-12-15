import HomerunCore
import SwiftUI
import UniformTypeIdentifiers

/// What this Mac serves: an organisation through a runner group, or picked repositories, and the
/// default environment's image. Saving starts serving.
struct ScopeForm: View {
    @Environment(AppModel.self) private var model
    @State private var draft: ScopeDraft
    @State private var choosingImage = false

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

            LabeledContent("Runner image") {
                HStack {
                    Text(draft.imagePath.isEmpty ? "None chosen" : draft.imagePath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(draft.imagePath.isEmpty ? .secondary : .primary)
                    Button("Choose…") { choosingImage = true }
                }
            }
            Text("The golden ext4 image you built (for now usually ~/Library/Application Support/s1/golden/runner-arm64.ext4; press ⌘⇧G in the file picker to type a path).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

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
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.item]) { result in
            if case let .success(url) = result { draft.imagePath = url.path }
        }
    }
}
