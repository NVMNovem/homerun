import Foundation

/// Which environments to rebuild because a newer GitHub runner is out (M3.3). GitHub stops
/// handing jobs to runners that fall too far behind, and a JIT runner in a throwaway VM cannot
/// update itself usefully, so the image is rebuilt instead. Only environments that follow the
/// latest runner (no pinned version) and whose image Homerun built from a recipe qualify.
public enum RunnerUpdate {
    /// How often the agent asks GitHub for the latest runner.
    public static let checkIntervalSeconds = 24 * 3600
    /// The first check after the agent starts, so a Mac that was off for a while catches up soon.
    public static let firstCheckSeconds = 10 * 60

    public static func outdated(_ environments: [RunnerEnvironment], latest: String) -> [String] {
        guard let newest = SwiftVersion(string: latest) else { return [] }
        return environments.filter { environment in
            guard let recipe = environment.recipe, recipe.runnerVersion == nil,
                  let built = environment.built, let have = SwiftVersion(string: built.runnerVersion) else { return false }
            return have < newest
        }.map(\.name)
    }
}
