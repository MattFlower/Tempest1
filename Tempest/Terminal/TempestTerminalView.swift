import SwiftUI
import GhosttyTerminal

struct TempestTerminalView: View {
    let terminalState: TerminalViewState

    var body: some View {
        TerminalSurfaceView(context: terminalState)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
