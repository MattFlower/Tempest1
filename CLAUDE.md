IMPORTANT!!

This project uses jj instead of git. All commands should be run using jj instead of git.

## Release Signing (project.yml)

The project uses xcodegen to generate the Xcode project from `project.yml`. The signing
configuration in `project.yml` is critical for releases (`just release`) and has been broken
multiple times. Follow these rules:

### Tempest app target
These settings in `Tempest.settings.base` are **required** — do not remove them:
- `CODE_SIGN_IDENTITY: "Apple Development"` — required for Xcode automatic signing to work
- `CODE_SIGN_STYLE: Automatic` — enables automatic provisioning
- `DEVELOPMENT_TEAM: 24P9P34MKT`
- `ENABLE_HARDENED_RUNTIME: YES` — required for notarization

### Non-app targets (TempestHook, any future helper tools)
Any non-app target that produces a binary bundled into Tempest.app **must** have:
- `SKIP_INSTALL: YES` — without this, the archive becomes a generic "Other Items" archive
  in Xcode Organizer instead of a proper app archive, which removes all distribution options
- `ENABLE_HARDENED_RUNTIME: YES` — required for notarization; distribution will fail without it

### After any change to project.yml
Always run `xcodegen generate` to regenerate the Xcode project, then verify releases
still work with `just release`.

## Terminal View Lifecycle

Terminal views (ghostty `TerminalViewState`) are expensive stateful objects — removing them
from the SwiftUI hierarchy destroys the terminal session. **Never use `if`/`switch` to
conditionally show or hide a view subtree that contains terminals.** Instead, keep terminals
in the hierarchy and toggle `opacity(0)` + `allowsHitTesting(false)` to hide them.

See `PaneView.swift` (tab switching) and `WorkspaceDetailView.swift` (view mode switching)
for the correct ZStack + opacity pattern. This bug has been reintroduced multiple times.
