import AppKit
import HomerunCore
import SwiftUI
import UniformTypeIdentifiers

/// The environments jobs run in: toolchains, default, runner version, size, build date, label and
/// running jobs, with background builds (progress, steps, live log) and an editor.
struct EnvironmentsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: EnvironmentDraft?
    @State private var removing: String?

    var body: some View {
        Form {
            if let configuration = model.configuration {
                ForEach(configuration.environments) { environment in
                    EnvironmentSection(environment: environment, edit: { editing = EnvironmentDraft(environment) },
                                       remove: { removing = environment.name })
                }
                Section {
                    HStack {
                        Text("Jobs pick an extra environment by its label. Builds run in the background; new jobs switch to a new image when it is ready, running jobs finish on the old one, and a failed build leaves the old image serving.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Add environment…") {
                            editing = EnvironmentDraft(budget: model.budget, swift: model.newestSwift)
                        }
                    }
                }
            } else {
                ContentUnavailableView("Nothing set up", systemImage: "shippingbox",
                                       description: Text("Choose what to serve under GitHub."))
            }
        }
        .formStyle(.grouped)
        // For "update available" next to each environment's toolchains.
        .task { await model.loadSwiftReleases() }
        .sheet(item: $editing) { draft in
            EnvironmentEditor(draft: draft) { editing = nil }
                .environment(model)
        }
        .confirmationDialog("Remove the \(removing ?? "") environment?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { model.removeEnvironment(removing) }
                removing = nil
            }
        } message: {
            Text("Jobs asking for its label stay queued until another Mac serves it. Running jobs finish.")
        }
    }
}

/// One environment with its build.
private struct EnvironmentSection: View {
    @Environment(AppModel.self) private var model
    let environment: RunnerEnvironment
    let edit: () -> Void
    let remove: () -> Void
    @State private var showingLog = false

    var body: some View {
        Section {
            if let recipe = environment.recipe, let mac = recipe.macOS {
                MacRecipeRows(recipe: mac, script: recipe.script)
            } else if let recipe = environment.recipe {
                LabeledContent("Swift") {
                    Text(recipe.swiftVersions.isEmpty ? "None"
                         : recipe.swiftVersions.map { $0 == recipe.effectiveDefaultSwift ? "\($0) (default)" : $0 }.joined(separator: ", "))
                }
                let updates = SwiftRelease.updates(installed: recipe.swiftVersions, releases: model.swiftReleases)
                if !updates.isEmpty {
                    HStack {
                        Label(updates.keys.sorted(by: SwiftVersion.isOrderedBefore)
                                .map { "Swift \($0) → \(updates[$0]!) is available" }.joined(separator: ", "),
                              systemImage: "arrow.up.circle")
                            .font(.callout)
                        Spacer()
                        Button("Update…", action: edit)
                    }
                }
                if !recipe.aptPackages.isEmpty {
                    LabeledContent("Extra packages", value: recipe.aptPackages.joined(separator: " "))
                }
                if !recipe.script.isEmpty {
                    LabeledContent("Your script", value: "\(recipe.script.split(separator: "\n").count) line(s)")
                }
            } else {
                LabeledContent("Image") {
                    Text(environment.rootfs).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Text("Made outside Homerun, so Homerun cannot rebuild it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Runs", value: "\(environment.os.label) \(environment.arch.label), \(environment.cpus) CPUs, \(gigabytes(environment.memoryBytes))")
            if environment.arch == .x64 {
                Text(EnvironmentDraft.x64Limits)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let built = environment.built {
                LabeledContent("Image") {
                    Text("\(built.macOSVersion.map { "macOS \($0), " } ?? "")runner \(built.runnerVersion), \(gigabytes(built.allocatedBytes)) on disk, built \(built.builtAt.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            LabeledContent("Jobs running", value: "\(running)")
            LabeledContent("Use it with") {
                CopyableSnippet(text: "runs-on: [self-hosted, \(environment.isDefault ? "homerun" : environment.label)]")
            }
            if let recipe = environment.recipe, recipe.swiftVersions.count > 1 {
                ForEach(recipe.swiftVersions.filter { $0 != recipe.effectiveDefaultSwift }, id: \.self) { version in
                    LabeledContent("Swift \(version)") {
                        CopyableSnippet(text: ProvisionScript.usageSnippet(swift: version))
                    }
                }
            }

            if environment.os == .linux {
                CacheRows(environment: environment)
            }

            if let build = model.build(environment.name) {
                BuildProgressView(build: build, showingLog: $showingLog)
            } else if environment.recipe != nil && environment.needsBuild {
                Label("The image does not match the recipe yet.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            HStack {
                if environment.recipe != nil {
                    Button("Edit…", action: edit)
                    if model.build(environment.name).map({ !$0.phase.isFinished }) == true {
                        Button("Cancel build") { model.cancelBuild(environment.name) }
                    } else {
                        Button("Build again") { model.rebuild(environment.name) }
                    }
                } else {
                    Button("Let Homerun build it") { model.adoptRecipe(environment.name) }
                }
                Spacer()
                if !environment.isDefault {
                    Button("Remove…", role: .destructive, action: remove)
                }
            }
            .disabled(model.working)

            if showingLog {
                BuildLogView(environment: environment.name)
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

    private var running: Int {
        model.status?.runners.filter { $0.environment == environment.name && $0.state == .busy }.count ?? 0
    }
}

/// What a macOS environment's image has.
private struct MacRecipeRows: View {
    let recipe: MacRecipe
    let script: String

    var body: some View {
        LabeledContent("Tools", value: recipe.xcode.map(MacRecipe.xcodeName) ?? "Command Line Tools")
        if !recipe.simulators.isEmpty { LabeledContent("Simulators", value: recipe.simulators.joined(separator: ", ")) }
        if !recipe.homebrewPackages.isEmpty { LabeledContent("Homebrew packages", value: recipe.homebrewPackages.joined(separator: " ")) }
        if !script.isEmpty { LabeledContent("Your script", value: "\(script.split(separator: "\n").count) line(s)") }
    }
}

/// The environment's build cache: on or off, its size, the limit, which jobs update it, and a
/// button to clear it.
private struct CacheRows: View {
    @Environment(AppModel.self) private var model
    let environment: RunnerEnvironment
    @State private var confirmingClear = false

    var body: some View {
        let settings = environment.cacheSettings
        Toggle(isOn: Binding(get: { settings.enabled }, set: { on in
            var changed = settings
            changed.enabled = on
            model.setCache(environment.name, changed)
        })) {
            Text("Build cache")
            Text("Jobs keep their checkout, dependencies and .build in \(ProvisionScript.workFolder) for the next job. Build with `swift build --scratch-path ../.build`.")
        }
        if settings.enabled {
            LabeledContent("Cache") {
                HStack {
                    Text(model.cacheBytes(environment.name).map { "\(gigabytes($0)) of \(gigabytes(settings.limitBytes))" } ?? "Empty")
                    Button("Clear cache…") { confirmingClear = true }
                        .disabled(model.cacheBytes(environment.name) == nil)
                        .confirmationDialog("Clear the \(environment.name) build cache?", isPresented: $confirmingClear) {
                            Button("Clear cache", role: .destructive) { model.clearCache(environment.name) }
                        } message: {
                            Text("The next job starts from an empty cache and builds everything once. Running jobs are not affected.")
                        }
                }
            }
            Picker("Limit", selection: Binding(get: { settings.limitBytes }, set: { bytes in
                var changed = settings
                changed.limitBytes = bytes
                model.setCache(environment.name, changed)
            })) {
                ForEach(limits(settings.limitBytes), id: \.self) { Text(gigabytes($0)).tag($0) }
            }
            Picker("Updated by", selection: Binding(get: { settings.updates }, set: { updates in
                var changed = settings
                changed.updates = updates
                model.setCache(environment.name, changed)
            })) {
                ForEach(CacheUpdates.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Text(settings.updates == .allJobs
                 ? "Every job that ends normally becomes the new cache. Every job reads it."
                 : "Pull requests and other events read the cache but leave it as it was.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The offered limits plus the current one.
    private func limits(_ current: UInt64) -> [UInt64] {
        Array(Set(CacheSettings.limitChoices + [current])).sorted()
    }
}

/// Phase, download progress and the script's steps of one build.
struct BuildProgressView: View {
    let build: ImageBuild
    @Binding var showingLog: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: symbol).foregroundStyle(color)
                Spacer()
                Button(showingLog ? "Hide log" : "Show log") { showingLog.toggle() }
                    .buttonStyle(.link)
            }
            if let detail = build.detail {
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if build.phase == .downloading || build.phase == .installing, let progress = build.progress {
                ProgressView(value: progress)
            }
            if !build.changes.isEmpty && !build.phase.isFinished {
                Text(build.changes.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            if build.phase == .building || build.phase == .failed || build.phase == .succeeded {
                ForEach(Array(build.steps.enumerated()), id: \.offset) { _, step in
                    Label(step.name, systemImage: step.state.symbolName)
                        .font(.callout)
                        .foregroundStyle(step.state == .failed ? Color.red : step.state == .pending ? Color.secondary : Color.primary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var title: String {
        switch build.phase {
        case .waitingForMemory: "Waiting to build"
        case .downloading: "Downloading"
        case .installing: "Installing macOS"
        case .building: "Building the image"
        case .succeeded: "Built"
        case .failed: "Build failed"
        case .cancelled: "Build cancelled"
        }
    }

    private var symbol: String {
        switch build.phase {
        case .waitingForMemory: "hourglass"
        case .downloading: "arrow.down.circle"
        case .installing: "internaldrive"
        case .building: "hammer"
        case .succeeded: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .cancelled: "stop.circle"
        }
    }

    private var color: Color {
        switch build.phase {
        case .failed: .red
        case .succeeded: .green
        default: .primary
        }
    }
}

extension BuildStep.State {
    var symbolName: String {
        switch self {
        case .pending: "circle"
        case .running: "circle.dotted.circle"
        case .done: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }
}

/// The build's log, refreshed every two seconds.
struct BuildLogView: View {
    @Environment(AppModel.self) private var model
    let environment: String
    @State private var text = ""

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Nothing yet." : text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .frame(height: 220)
        .task(id: environment) {
            while !Task.isCancelled {
                text = await model.logs(runner: ImageBuild.logName(environment), lines: 400)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// Monospaced text with a Copy button.
struct CopyableSnippet: View {
    let text: String

    var body: some View {
        HStack {
            Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}

/// Adds or changes an environment: toolchains, default, packages, the person's script, VM size.
struct EnvironmentEditor: View {
    @Environment(AppModel.self) private var model
    @State var draft: EnvironmentDraft
    let close: () -> Void

    private var existing: RunnerEnvironment? {
        model.configuration?.environments.first { $0.name == draft.name && !draft.isNew }
    }

    private var problem: String? {
        if draft.os == .macOS, let problem = MacRecipe.hostProblem(macOSMajorVersion: model.localFacts.macOSMajorVersion) { return problem }
        return draft.problem(existing: draft.isNew ? (model.configuration?.environments ?? []) : [], budget: model.budget)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                if draft.isNew {
                    Section {
                        Picker("Runs", selection: $draft.os) {
                            Text("Linux").tag(RunnerOS.linux)
                            Text("macOS").tag(RunnerOS.macOS)
                        }
                        TextField("Name", text: $draft.name, prompt: Text(draft.os == .macOS ? "macos" : "swift-next"))
                        Text("Jobs choose it with the label homerun-\(draft.name.isEmpty ? "<name>" : draft.name).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if draft.os == .linux {
                            Picker("Architecture", selection: $draft.arch) {
                                Text("ARM64 (native)").tag(RunnerArch.arm64)
                                Text("X64 (Intel, through Rosetta)").tag(RunnerArch.x64)
                            }
                        } else {
                            Text(EnvironmentDraft.macLimits)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if draft.arch == .x64 {
                            Text(EnvironmentDraft.x64Limits)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if draft.os == .macOS { MacToolsSection(draft: $draft) } else { swiftSection }
                Section("Your steps") {
                    if draft.os == .macOS {
                        TextField("Homebrew packages", text: $draft.packages, prompt: Text("swiftlint xcbeautify"))
                    } else {
                        TextField("Extra Ubuntu packages", text: $draft.packages, prompt: Text("libssl-dev protobuf-compiler"))
                    }
                    Text("A script run \(draft.os == .macOS ? "as the runner user, who has sudo," : "as root") at the end of the build (bash, stops at the first error):")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $draft.script)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 90)
                }
                Section("VM size") {
                    Stepper("\(draft.cpus) CPUs", value: $draft.cpus, in: 1...16)
                    Stepper("\(draft.memoryGB) GB memory", value: $draft.memoryGB, in: 2...64)
                    Text("This Mac has \(gigabytes(model.budget.budgetBytes)) for jobs; a job starts only when its VM fits next to running ones.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !changes.isEmpty {
                    Section("What saving changes") {
                        ForEach(changes, id: \.self) { Text($0) }
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if let problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add and build" : "Save and build") {
                    model.save(draft)
                    close()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil || model.working)
            }
            .padding()
        }
        .frame(width: 520, height: 640)
        .onChange(of: draft.os) { _, os in
            draft.packages = ""
            if os == .macOS {
                draft.arch = .arm64
                if draft.name.isEmpty { draft.name = "macos" }
            }
        }
    }

    private var swiftSection: some View {
        Section("Swift toolchains") {
            ForEach(versions, id: \.self) { version in
                Toggle(isOn: Binding(
                    get: { draft.swiftVersions.contains(version) },
                    set: { on in if on { draft.swiftVersions.insert(version) } else { draft.swiftVersions.remove(version) } })) {
                    Text("Swift \(version)")
                }
            }
            if draft.swiftVersions.count > 1 {
                Picker("On PATH", selection: $draft.defaultSwift) {
                    Text("The newest").tag(String?.none)
                    ForEach(draft.swiftVersions.sorted { SwiftVersion.isOrderedBefore($1, $0) }, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
            Text("Each toolchain is in /opt/swift/<version>; the one on PATH is /opt/swift/bin. Node and Python come later.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Offered versions: swift.org's list plus whatever the recipe already has.
    private var versions: [String] {
        let offered = model.swiftReleases.map(\.version)
        let extra = draft.swiftVersions.filter { !offered.contains($0) }
        return extra.sorted { SwiftVersion.isOrderedBefore($1, $0) } + offered
    }

    private var changes: [String] {
        guard !draft.isNew else { return [] }
        return draft.recipe.changes(from: existing?.built?.recipe)
    }
}

/// The macOS part of the editor: Xcode, simulators and the macOS version.
private struct MacToolsSection: View {
    @Binding var draft: EnvironmentDraft
    @State private var choosing = false

    var body: some View {
        Section("Tools") {
            LabeledContent("Xcode") {
                Text(draft.xcode.map(MacRecipe.xcodeName) ?? "None, only the Command Line Tools")
                Button(draft.xcode == nil ? "Choose…" : "Change…") { choosing = true }
                if draft.xcode != nil { Button("Remove") { draft.xcode = nil } }
            }
            HStack {
                Text("Download the .xip from Apple with your Apple Account and choose it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("Xcode downloads", destination: URL(string: "https://developer.apple.com/download/all/?q=Xcode")!)
                    .font(.caption)
            }
            if draft.xcode != nil {
                ForEach(MacRecipe.simulatorPlatforms, id: \.self) { platform in
                    Toggle("\(platform) simulator", isOn: Binding(
                        get: { draft.simulators.contains(platform) },
                        set: { on in if on { draft.simulators.insert(platform) } else { draft.simulators.remove(platform) } }))
                }
            }
            TextField("At least macOS", text: $draft.minimumMacOS, prompt: Text("the one already on this Mac"))
            Text("Fill in a version, like 27.1, to build on a newer macOS; that downloads about 25 GB again. While building, macOS may ask whether Homerun may find devices on your local network. Allow it: that is how Homerun reaches the new VM.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "xip") ?? .data]) { result in
            if case let .success(url) = result { draft.xcode = url.path }
        }
    }
}
