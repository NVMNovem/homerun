import AppKit
import HomerunCore
import SwiftUI

/// The agent, serving, the command line tool, and what Homerun does not send anywhere.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingRemoval = false
    @State private var cliMessage: String?

    var body: some View {
        Form {
            Section("Background agent") {
                LabeledContent("Status", value: agentState)
                Text("The agent starts at login and serves jobs whether this window or the app is open or not.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    if !model.agentRegistered {
                        Button("Allow the agent") { model.registerAgent() }
                    }
                    if model.configuration != nil, model.status != nil { ServeControls() }
                    Spacer()
                    if model.agentRegistered {
                        Button("Remove the agent…", role: .destructive) { confirmingRemoval = true }
                    }
                }
                .disabled(model.working)
            }

            Section("Command line") {
                LabeledContent("homerun") {
                    Text(model.cliPath).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                HStack {
                    Button("Install the homerun command") { installCLI() }
                    if let cliMessage { Text(cliMessage).font(.caption).foregroundStyle(.secondary) }
                }
                Text("Puts a small `homerun` script in ~/.local/bin that runs the one inside this app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("About") {
                let build = BuildInfo.current
                LabeledContent("Version", value: build.version)
                LabeledContent("Build", value: build.build)
                if let commit = build.commit {
                    LabeledContent("Commit") {
                        Link(commit, destination: URL(string: "https://github.com/NVMNovem/homerun/commit/\(commit)")!)
                    }
                }
                if let builtAt = build.builtAt { LabeledContent("Built", value: builtAt) }
                Text("Homerun is open source (Apache-2.0) and sends no crash reports or telemetry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("github.com/NVMNovem/homerun", destination: URL(string: "https://github.com/NVMNovem/homerun")!)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove the Homerun agent?", isPresented: $confirmingRemoval) {
            Button("Stop all jobs and remove", role: .destructive) { model.unregisterAgent() }
        } message: {
            Text("Running jobs stop and fail on GitHub, and this Mac stops serving until you allow the agent again. Your settings and images stay.")
        }
    }

    private var agentState: String {
        if !model.agentRegistered { return "Not allowed yet" }
        return model.status == nil ? "Allowed, not answering" : "Running"
    }

    /// Same wrapper as Scripts/install.sh: the CLI must run from inside the bundle so launchd
    /// finds the agent.
    private func installCLI() {
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let script = "#!/bin/sh\nexec \"\(model.cliPath)\" \"$@\"\n"
        do {
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let target = bin.appendingPathComponent("homerun")
            try Data(script.utf8).write(to: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            cliMessage = "Installed in ~/.local/bin."
        } catch {
            cliMessage = "Could not install: \(error.localizedDescription)"
        }
    }
}
