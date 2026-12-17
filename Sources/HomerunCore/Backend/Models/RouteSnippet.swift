import Foundation

/// The workflow snippets the app and `homerun route` show: how a workflow picks this Mac when it
/// is there and a GitHub-hosted runner when it is not.
public enum RouteSnippet {
    /// The route action, pinned to its major version.
    public static let action = "NVMNovem/homerun-route@1"
    public static let actionURL = URL(string: "https://github.com/NVMNovem/homerun-route")!

    /// Token path (M3.7): a small route job reads `HOMERUN_HEARTBEAT` and the real job runs where
    /// it says. The route job itself runs on GitHub-hosted (about one billed minute per run).
    public static func heartbeat(os: RunnerOS = .linux, variable: HeartbeatVariable = HeartbeatVariable()) -> String {
        """
        jobs:
          route:
            runs-on: ubuntu-latest
            outputs:
              runs-on: ${{ steps.route.outputs.runs-on }}
            steps:
              - id: route
                uses: \(action)
                with:
                  heartbeat: ${{ vars.\(variable.name) }}
                  os: \(os.heartbeatName)
          build:
            needs: route
            runs-on: ${{ fromJSON(needs.route.outputs.runs-on) }}
            steps:
              - uses: actions/checkout@v4
        """
    }

    /// The routing variable (M3.2): no extra job, but only as current as the last time this Mac
    /// (or the Homerun service's watchdog) set it.
    public static func plainVariable(_ variable: FallbackVariable = FallbackVariable()) -> String {
        """
        jobs:
          build:
            runs-on: ${{ vars.\(variable.name) || '\(variable.fallbackValue)' }}
            steps:
              - uses: actions/checkout@v4
        """
    }
}
