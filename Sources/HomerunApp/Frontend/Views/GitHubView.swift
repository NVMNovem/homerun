import HomerunCore
import SwiftUI

/// GitHub access (service sign-in or token) and what this Mac serves.
struct GitHubView: View {
    @Environment(AppModel.self) private var model
    @State private var replacingAccess = false

    var body: some View {
        Form {
            Section("Access") {
                switch model.agentFacts?.credential ?? SystemFacts.Credential.none {
                case .service:
                    let account = model.agentFacts?.serviceAccount
                    LabeledContent("Signed in", value: account.map { "\($0.login) at \($0.service.host ?? $0.service.absoluteString)" } ?? "Homerun service")
                    HStack {
                        Link("Install the Homerun app on more accounts…", destination: SignInOptions.installAppURL)
                        Spacer()
                        Button("Sign out") { model.signOut() }.disabled(model.working)
                    }
                case .token:
                    LabeledContent("Fine-grained token", value: "in the Keychain")
                    if let expiry = model.agentFacts?.tokenExpiresAt {
                        LabeledContent("Expires") { Text(expiry, style: .date) }
                    }
                    if replacingAccess {
                        SignInOptions()
                    } else {
                        Button("Sign in or replace the token…") { replacingAccess = true }
                    }
                case .none:
                    SignInOptions()
                }
            }

            Section("What this Mac serves") {
                ScopeForm(initial: model.configuration.map(ScopeDraft.init) ?? ScopeDraft())
                    .id(model.configuration?.scope)
            }

            if let configuration = model.configuration {
                RoutingSection(configuration: configuration)
                SmokeTestSection(scope: configuration.scope)
            }
        }
        .formStyle(.grouped)
    }
}
