import AppKit
import HomerunCore
import SwiftUI
import UniformTypeIdentifiers

/// The environments this Mac runs jobs in. Read-only for now apart from the default image;
/// building images from toolchain choices comes with the Environments milestone.
struct EnvironmentsView: View {
    @Environment(AppModel.self) private var model
    @State private var choosingImage = false

    var body: some View {
        Form {
            if let configuration = model.configuration {
                ForEach(configuration.environments) { environment in
                    Section {
                        LabeledContent("Runs", value: "\(environment.os.label) \(environment.arch.label)")
                        LabeledContent("VM size", value: "\(environment.cpus) CPUs, \(gigabytes(environment.memoryBytes))")
                        LabeledContent("Image") {
                            HStack {
                                Text(environment.rootfs)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                imageState(environment)
                            }
                        }
                        LabeledContent("Jobs running", value: "\(running(environment))")
                        LabeledContent("Use it with") {
                            let snippet = "runs-on: [self-hosted, \(environment.isDefault ? "homerun" : environment.label)]"
                            HStack {
                                Text(snippet).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                Button("Copy") { copy(snippet) }
                            }
                        }
                        if environment.isDefault {
                            Button("Choose another image…") { choosingImage = true }
                                .disabled(model.working)
                        }
                    } header: {
                        HStack {
                            Text(environment.name)
                            if environment.isDefault { Text("Default").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(environment.label).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Text("Building images in Homerun, with Swift toolchains and your own steps, is coming next. Until then an environment points at an image you built.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                ContentUnavailableView("Nothing set up", systemImage: "shippingbox",
                                       description: Text("Choose what to serve under GitHub."))
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.item]) { result in
            guard case let .success(url) = result, let configuration = model.configuration else { return }
            var draft = ScopeDraft(configuration)
            draft.imagePath = url.path
            model.apply(draft)
        }
    }

    private func running(_ environment: RunnerEnvironment) -> Int {
        model.status?.runners.filter { $0.environment == environment.name && $0.state == .busy }.count ?? 0
    }

    @ViewBuilder private func imageState(_ environment: RunnerEnvironment) -> some View {
        if model.agentFacts?.environments[environment.name] == false {
            Label("Missing", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
