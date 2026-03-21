import SwiftUI
import GhosttyTerminal

@main
struct TempestApp: App {
    var body: some Scene {
        WindowGroup {
            TerminalSpikeView()
                .frame(minWidth: 800, minHeight: 600)
        }
    }
}

struct TerminalSpikeView: View {
    @State private var terminalState = TerminalViewState(
        configSource: .none,
        theme: .default,
        terminalConfiguration: TerminalConfiguration()
            .fontFamily("MenloLGS Nerd Font Mono")
            .fontSize(14)
            .custom("command", "/bin/zsh")
    )

    var body: some View {
        TerminalSurfaceView(context: terminalState)
            .onAppear {
                terminalState.onClose = { processAlive in
                    print("Terminal closed, process alive: \(processAlive)")
                }
            }
    }
}
