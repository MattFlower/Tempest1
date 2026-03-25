import SwiftUI

struct OnboardingSheet: View {
    @Bindable var manager: WorkspaceManager
    let onComplete: () -> Void

    @State private var workspaceRoot: String
    @State private var gitFound = false
    @State private var jjFound = false
    @State private var claudeFound = false
    @State private var ghFound = false
    @State private var checking = true

    init(manager: WorkspaceManager, onComplete: @escaping () -> Void) {
        self.manager = manager
        self.onComplete = onComplete
        _workspaceRoot = State(initialValue: manager.config.workspaceRoot)
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "bolt.horizontal.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.indigo)

            Text("Welcome to Tempest")
                .font(.title.bold())

            Text("Parallel Claude Code sessions, each in their own workspace.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Workspace Root")
                    .font(.caption.weight(.semibold))
                HStack {
                    TextField("Path", text: $workspaceRoot)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse...") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let url = panel.url {
                            workspaceRoot = url.path
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                BinaryCheckRow(name: "git", found: gitFound, checking: checking)
                BinaryCheckRow(name: "jj", found: jjFound, checking: checking, optional: true)
                BinaryCheckRow(name: "claude", found: claudeFound, checking: checking)
                BinaryCheckRow(name: "gh", found: ghFound, checking: checking, optional: true)
            }

            Divider()

            Button("Get Started") {
                manager.config.workspaceRoot = workspaceRoot
                try? manager.config.save(to: AppConfig.configFileURL)
                onComplete()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(checking || !gitFound || !claudeFound)
        }
        .padding(32)
        .frame(width: 450)
        .task {
            await checkBinaries()
        }
    }

    private func checkBinaries() async {
        let resolver = PathResolver()
        gitFound = (try? resolver.resolve(binary: "git", configuredPath: manager.config.gitPath)) != nil
        jjFound = (try? resolver.resolve(binary: "jj", configuredPath: manager.config.jjPath)) != nil
        claudeFound = (try? resolver.resolve(binary: "claude", configuredPath: manager.config.claudePath)) != nil
        ghFound = (try? resolver.resolve(binary: "gh", configuredPath: manager.config.ghPath)) != nil
        checking = false
    }
}

struct BinaryCheckRow: View {
    let name: String
    let found: Bool
    let checking: Bool
    var optional: Bool = false

    var body: some View {
        HStack {
            if checking {
                ProgressView()
                    .controlSize(.small)
            } else if found {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if optional {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.yellow)
            } else {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
            Text(name)
                .font(.body.monospaced())
            Spacer()
            if !checking && !found {
                if optional {
                    Text("Not installed — \(name) repositories won't be available")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                } else {
                    Text("Not found")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
        }
    }
}
