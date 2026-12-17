import HomerunCore
import SwiftUI

/// How workflows fall back to GitHub-hosted runners while this Mac is away (M3.2, M3.7): the
/// heartbeat for the route action, the plain routing variable, and the snippets for both.
struct RoutingSection: View {
    @Environment(AppModel.self) private var model
    let configuration: PoolConfiguration

    private var heartbeatOn: Bool { configuration.heartbeatVariable != nil }
    private var variableOn: Bool { configuration.fallbackVariable != nil }

    var body: some View {
        Section("When this Mac is away") {
            Text("Jobs that ask for Homerun wait while this Mac sleeps or is off. These let a workflow run on a GitHub-hosted runner instead.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(isOn: Binding(get: { heartbeatOn }, set: { model.setRouting(variable: variableOn, heartbeat: $0) })) {
                VStack(alignment: .leading) {
                    Text("Write the \(HeartbeatVariable.defaultName) variable every minute")
                    Text("For the route action. Works with a token; no Homerun service needed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(model.working)
            if heartbeatOn {
                snippet(RouteSnippet.heartbeat(variable: configuration.heartbeatVariable ?? HeartbeatVariable()))
                Link("About the route action", destination: RouteSnippet.actionURL).font(.caption)
            }

            Toggle(isOn: Binding(get: { variableOn }, set: { model.setRouting(variable: $0, heartbeat: heartbeatOn) })) {
                VStack(alignment: .leading) {
                    Text("Keep the \((configuration.fallbackVariable ?? FallbackVariable()).name) variable pointed at this Mac")
                    Text("No extra job. With a token it is not reset if this Mac crashes or loses its network; the Homerun service's watchdog does reset it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(model.working)
            if variableOn {
                snippet(RouteSnippet.plainVariable(configuration.fallbackVariable ?? FallbackVariable()))
            }
        }
    }

    private func snippet(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            Button("Copy") { model.copy(text) }.controlSize(.small)
        }
    }
}
