import Foundation

/// The app window's sidebar, in order. Plain data so the navigation is tested on Linux.
public enum AppSection: String, Sendable, CaseIterable, Identifiable, Codable {
    case overview, jobs, environments, github, settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .jobs: "Jobs"
        case .environments: "Environments"
        case .github: "GitHub"
        case .settings: "Settings"
        }
    }

    public var symbolName: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .jobs: "list.bullet.rectangle"
        case .environments: "shippingbox"
        case .github: "person.crop.circle"
        case .settings: "gearshape"
        }
    }

    /// The count next to the sidebar item: running jobs on Jobs, nothing elsewhere.
    public func badge(_ status: RunnerPoolStatus?) -> Int {
        guard self == .jobs, let status else { return 0 }
        return status.busyCount
    }

    /// Where to send the person for this summary, from the menu bar's "Open Homerun".
    public static func destination(for summary: StatusSummary) -> AppSection {
        switch summary.tone {
        case .working: .jobs
        default: .overview
        }
    }
}
