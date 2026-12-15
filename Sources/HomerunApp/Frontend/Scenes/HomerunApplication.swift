import AppKit
import HomerunCore
import SwiftUI

/// Homerun.app: a window with a sidebar and a menu bar extra, both over the agent's XPC
/// interface. The bundle is `LSUIElement`, so the Dock icon only shows while the window is open.
/// Closing the window or quitting the app leaves the agent serving.
@main
struct HomerunApplication: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Homerun", id: MainWindow.id) {
            MainWindow()
                .environment(model)
                .tint(.homerun)
                .onAppear { DockIcon.show() }
                .onDisappear { DockIcon.hide() }
        }
        .defaultSize(width: 920, height: 620)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarPanel()
                .environment(model)
                .tint(.homerun)
        } label: {
            MenuBarLabel(summary: model.summary, busy: model.status?.busyCount ?? 0)
        }
        .menuBarExtraStyle(.window)
    }
}
