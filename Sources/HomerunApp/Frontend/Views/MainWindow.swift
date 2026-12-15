import HomerunCore
import SwiftUI

/// The window: the first run until it is done, then a sidebar with Overview, Jobs, Environments,
/// GitHub and Settings.
struct MainWindow: View {
    static let id = "main"

    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if !model.loaded {
                ProgressView("Asking the Homerun agent…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.showsFirstRun {
                OnboardingView()
            } else {
                NavigationSplitView {
                    List(selection: selection) {
                        ForEach(AppSection.allCases) { section in
                            Label(section.title, systemImage: section.symbolName)
                                .badge(section.badge(model.status))
                                .tag(section)
                        }
                    }
                    .navigationSplitViewColumnWidth(min: 180, ideal: 200)
                } detail: {
                    detail
                        .safeAreaInset(edge: .bottom) { ErrorBanner() }
                        .navigationTitle(model.section.title)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    private var selection: Binding<AppSection?> {
        Binding(get: { model.section }, set: { if let section = $0 { model.section = section } })
    }

    @ViewBuilder private var detail: some View {
        switch model.section {
        case .overview: OverviewView()
        case .jobs: JobsView()
        case .environments: EnvironmentsView()
        case .github: GitHubView()
        case .settings: SettingsView()
        }
    }
}
