import HomerunCore
import SwiftUI

/// The ways to give this Mac GitHub access: sign in to Novem's shared Homerun service
/// (recommended), to your own service, or paste a fine-grained token.
struct SignInOptions: View {
    @Environment(AppModel.self) private var model
    @State private var ownService = ""
    @State private var token = ""

    static let installAppURL = URL(string: "https://github.com/apps/homerun-runners/installations/new")!

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let pending = model.pendingSignIn {
                waiting(pending)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Install the Homerun app on GitHub, on the organisation or the repositories this Mac serves.")
                    Link("Install the Homerun app…", destination: Self.installAppURL)
                    Text("2. Sign in. GitHub shows a code page; Homerun fills nothing in for you.")
                    Button("Sign in with GitHub") { model.signIn() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.working)
                }

                DisclosureGroup("Other ways") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Your own Homerun service").font(.headline)
                        HStack {
                            TextField("https://homerun.example.com", text: $ownService)
                                .textFieldStyle(.roundedBorder)
                            Button("Sign in") {
                                guard let url = URL(string: ownService.trimmingCharacters(in: .whitespaces)) else { return }
                                model.signIn(service: url)
                            }
                            .disabled(ownService.isEmpty || model.working)
                        }

                        Text("A fine-grained token").font(.headline)
                        Text("Organisation: Self-hosted runners and Variables (read and write). Repositories: Administration (read and write), Actions (read), Variables (read and write), Metadata (read). The token goes to the agent, which keeps it in your Keychain.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            SecureField("github_pat_…", text: $token)
                                .textFieldStyle(.roundedBorder)
                            Button("Save token") {
                                model.saveToken(token)
                                token = ""
                            }
                            .disabled(token.isEmpty || model.working)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    private func waiting(_ pending: ServiceSignIn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Enter this code on GitHub:")
            HStack {
                Text(pending.userCode)
                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                Button("Copy") { model.copySignInCode() }
            }
            HStack {
                ProgressView().controlSize(.small)
                Text("Waiting for GitHub…").foregroundStyle(.secondary)
                Link("Open GitHub again", destination: pending.verificationURI)
            }
        }
    }
}
