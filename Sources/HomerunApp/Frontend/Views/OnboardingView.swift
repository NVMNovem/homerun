import HomerunCore
import SwiftUI

/// The first run, without Terminal: this Mac's checks, the kernel, the background agent, GitHub
/// and what to serve. Each step is done when the Mac's state says so, so it resumes after a quit.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var showingLog = false

    var body: some View {
        let current = model.onboardingStep
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Set up Homerun").font(.title2.bold()).padding(.bottom, 6)
                let steps = Onboarding.visibleSteps(current: current)
                let index = steps.firstIndex(of: current) ?? steps.count
                ForEach(Array(steps.enumerated()), id: \.element) { offset, step in
                    Label(step.title, systemImage: offset < index ? "checkmark.circle.fill"
                        : offset == index ? "circle.inset.filled" : "circle")
                        .foregroundStyle(offset == index ? .primary : .secondary)
                }
                Spacer()
            }
            .padding(24)
            .frame(width: 230, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(.background.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(current.title).font(.title.bold())
                    content(current)
                    ErrorBanner()
                }
                .padding(32)
                .frame(maxWidth: 620, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private func content(_ step: OnboardingStep) -> some View {
        switch step {
        case .systemCheck:
            Text("This Mac cannot run Homerun yet:")
            ForEach(Onboarding.blockers(model.localFacts), id: \.name) { check in
                Label(check.detail, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
            checkAgain

        case .agent:
            Text("Homerun runs jobs from a small background agent. It starts at login and keeps serving when this window or the app is closed.")
                .fixedSize(horizontal: false, vertical: true)
            if let mismatch = model.agentMismatch {
                Text(mismatch)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if AgentClient.current.isOutdated {
                    Button("Reopen Homerun") { AppRelauncher.relaunch() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Run the agent from this app") { model.resetAgent() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.working)
                }
            } else if model.agentRegistered {
                Text("The agent is allowed but does not answer yet. Under System Settings, General, Login Items, allow Homerun; if it is on but not running in the background, switch it off and on again.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = model.agentProblem {
                    Text(problem)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    checkAgain
                    Button("Restart the agent") { model.resetAgent() }.disabled(model.working)
                }
            } else {
                Text("macOS may ask you to allow it under System Settings, General, Login Items. Homerun opens that page if so.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Allow the background agent") { model.registerAgent() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.working)
            }

        case .kernel:
            Text("Job VMs boot a small Linux kernel: the one Apple's Containerization is tested with, from the Kata Containers project. Homerun downloads it once (a 290 MB archive, of which 15 MB is kept) and checks its checksum.")
                .fixedSize(horizontal: false, vertical: true)
            if let progress = model.status?.kernelProgress {
                ProgressView(value: progress) { Text("Downloading the kernel…") }
            } else {
                Button("Download the kernel") { model.installKernel() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.working)
            }

        case .github:
            Text("Homerun needs to register runners on GitHub. Signing in to Novem's shared Homerun service is the easy way: this Mac gets one-job runner configurations and never holds a GitHub key.")
                .fixedSize(horizontal: false, vertical: true)
            SignInOptions()

        case .scope:
            ScopeForm(initial: ScopeDraft())

        case .image:
            let missing = (model.agentFacts?.environments ?? [:]).filter { !$0.value }.keys.sorted()
            ForEach(missing, id: \.self) { name in
                if let build = model.build(name) {
                    Text(build.phase.isFinished ? "The \(name) image:" : "Homerun builds the \(name) image now: Ubuntu 24.04, the GitHub runner and Swift. The first build takes about ten minutes, most of it downloads.")
                        .fixedSize(horizontal: false, vertical: true)
                    BuildProgressView(build: build, showingLog: $showingLog)
                    if build.phase == .failed || build.phase == .cancelled {
                        Button("Try again") { model.rebuild(name) }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.working)
                    }
                    if showingLog { BuildLogView(environment: name) }
                } else if model.configuration?.environments.first(where: { $0.name == name })?.recipe != nil {
                    Text("The \(name) image is not built yet.")
                    Button("Build it") { model.rebuild(name) }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.working)
                } else {
                    Text("The image of \(name) is gone. Let Homerun build one instead.")
                    Button("Build it with Homerun") { model.adoptRecipe(name) }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.working)
                }
            }

        case .done:
            EmptyView()
        }
    }

    private var checkAgain: some View {
        Button("Check again") { Task { await model.refresh() } }
            .disabled(model.working)
    }
}
