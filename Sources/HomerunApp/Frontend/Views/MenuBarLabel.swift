import HomerunCore
import SwiftUI

/// The menu bar icon: the Homerun glyph while all is well, the summary's symbol when something
/// needs a look, and the number of running jobs next to it.
struct MenuBarLabel: View {
    let summary: StatusSummary
    let busy: Int

    var body: some View {
        switch summary.tone {
        case .idle:
            Image(systemName: "baseball.diamond.bases")
        case .working:
            Label("\(busy)", systemImage: "baseball.diamond.bases")
                .labelStyle(.titleAndIcon)
        case .off, .attention:
            Image(systemName: summary.symbolName)
        }
    }
}
