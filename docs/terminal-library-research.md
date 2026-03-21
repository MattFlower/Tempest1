# Terminal Emulation Library Research for Tempest

**Date:** 2026-03-20

## Context

Tempest needs a high-quality embedded terminal that can run Neovim and Claude Code CLI well on a 52" 6K display. This document evaluates the practical options for terminal emulation in a native macOS app (Swift/SwiftUI/AppKit).

---

## 1. libghostty (Ghostty's Embeddable Terminal Library)

**Repository:** https://github.com/ghostty-org/ghostty (47.9k stars, 528 contributors, MIT license)
**Reference app:** https://github.com/ghostty-org/ghostling (minimal C example)
**Announcement:** https://mitchellh.com/writing/libghostty-is-coming

### What It Is

libghostty is the core of Ghostty extracted as a C-ABI compatible library. Ghostty itself (the macOS terminal app) is a consumer of this library -- the macOS GUI is written in Swift using AppKit/SwiftUI and links against the libghostty C API. The project moved to non-profit governance (fiscally sponsored by Hack Club) in late 2025, explicitly rejecting VC funding.

### Current State (March 2026)

The library is available in two forms:

- **libghostty-vt**: A zero-dependency library (not even libc) for VT sequence parsing and terminal state management. The Zig API is usable; the C API exists but is still "public alpha" without stability guarantees. Mitchell Hashimoto hoped to ship a tagged release "within 6 months" of the announcement.
- **Full libghostty**: The complete library as used by Ghostty's own macOS and Linux apps. This includes GPU rendering (Metal on macOS), font handling, input processing, and the full terminal view. This is what third-party apps actually link against today.

There is also **libghostty-spm**, a community project that distributes a prebuilt `GhosttyKit.xcframework` as a Swift Package for easy integration.

### Terminal Features

libghostty inherits Ghostty's full feature set:
- **Colors:** Full 24-bit true color, 256-color palette
- **Mouse:** X10, normal, button, any-event tracking modes; SGR, URxvt, UTF8 mouse reporting
- **Keyboard:** Kitty keyboard protocol support
- **Unicode:** Full Unicode, grapheme cluster handling, emoji
- **Graphics:** Kitty graphics protocol, Sixel
- **Rendering:** Metal on macOS (Ghostty is the only terminal besides iTerm2 using Metal directly), OpenGL on Linux
- **Neovim:** Synchronized rendering support (prevents frame tearing), designed for Neovim use
- **Other:** Hyperlinks (OSC 8), light/dark mode notifications, native tabs/splits

### Integration with Swift/AppKit/SwiftUI

Ghostty's own macOS app demonstrates the integration pattern:
- Written in Swift, uses AppKit and SwiftUI
- Links against the libghostty C API via a bridging header
- Uses Metal for GPU-accelerated rendering

Third-party apps follow the same pattern. cmux, for example, includes ghostty as a git submodule, has a `ghostty.h` header and a `cmux-Bridging-Header.h` for Swift-C interop. It reads Ghostty's existing config for themes, fonts, and colors.

### Known Third-Party Apps Using libghostty

The ecosystem is large and growing rapidly (30+ projects in the awesome-libghostty list):

| App | Description | Relevance to Tempest |
|-----|-------------|---------------------|
| **cmux** | Ghostty-based macOS terminal for AI coding agents (vertical tabs, notifications, browser pane). Swift/AppKit. AGPL-3.0. | Very high -- similar use case to Tempest |
| **Commander** | AI workspace for coding agents with diff review, git workflow, worktree management | Very high -- direct competitor using libghostty |
| **OpenOwl** | macOS Git GUI + terminal, Swift + Metal | High -- demonstrates Swift + Metal embedding |
| **fantastty** | macOS terminal with session workspaces, notes, live tab previews | High -- workspace-oriented terminal |
| **Supacode** | Command center for running coding agents in parallel | High -- parallel agent orchestrator |
| **OrbStack** | Docker/Linux environment (commercial product) | Validates production readiness |
| **Ghostree** | Ghostty fork with git worktree and AI agent support | Relevant to worktree use case |
| **agtmux-term** | AI-agent-aware terminal with SwiftUI sidebar | Demonstrates SwiftUI integration |
| **Watchtower** | Stacked terminal with integrated browser pane | UI patterns |
| **mdnb** | Markdown editor with embedded Ghostty terminal | Terminal-in-editor pattern |
| **Echo** (iOS) | SSH and Mosh client for iOS | Cross-platform potential |

### Assessment

| Criterion | Rating | Notes |
|-----------|--------|-------|
| **Maturity** | High (with caveats) | Used by Ghostty itself (millions of users) and OrbStack (commercial). API is not yet "stable" officially, but many apps ship on it today. |
| **Neovim compatibility** | Excellent | Synchronized rendering, Kitty keyboard protocol, full mouse support, true color. Ghostty is widely used by Neovim users. |
| **AppKit/SwiftUI** | Both | Ghostty's own app uses both. Third-party apps demonstrate both patterns. |
| **License** | MIT | Permissive, no concerns. |
| **Maintenance** | Very active | 15,400+ commits, daily activity, backed by non-profit governance. Mitchell Hashimoto is the primary maintainer. |
| **Rendering quality** | Excellent | Metal GPU rendering, designed for high-DPI displays. |
| **Integration complexity** | Medium | No official stable SDK yet. Must use git submodule or libghostty-spm. Bridging header required. Many reference apps to learn from. |

### Risks

- API is explicitly "not stable" -- breaking changes are possible
- Building from source requires Zig 0.15.x toolchain
- No official "embed Ghostty in your app" tutorial/documentation yet (community-driven)
- Heavy dependency -- you're pulling in a significant Zig codebase

---

## 2. SwiftTerm

**Repository:** https://github.com/migueldeicaza/SwiftTerm (1,426 stars, MIT license)
**Author:** Miguel de Icaza (creator of GNOME, Mono, Xamarin)
**Latest release:** v1.12.0 (March 15, 2026) -- 978 commits, 23 releases

### What It Is

A pure Swift VT100/Xterm terminal emulator library with UI-agnostic engine and platform-specific frontends for macOS (AppKit NSView) and iOS (UIKit UIView). Designed specifically for embedding.

### Current State (March 2026)

Actively maintained with rapid release cadence (5 releases in Feb-March 2026 alone). Miguel de Icaza continues to maintain it personally. The library is mature (6+ years of development) and used in shipping commercial products.

### Terminal Features

- **Colors:** ANSI, 256-color, 24-bit true color
- **Mouse:** Mouse event support (has some open issues with selection under tmux, auto-scroll during drag)
- **Keyboard:** Standard xterm keyboard handling (no Kitty keyboard protocol mentioned)
- **Unicode:** Advanced Unicode support, grapheme clusters, emoji (better than xterm.js per author)
- **Graphics:** Sixel, iTerm2 image protocol, Kitty graphics protocol
- **Rendering:** CoreText-based by default; optional Metal GPU renderer (macOS, iOS, visionOS)
- **Other:** Hyperlinks (OSC 8), built-in search/find bar, terminal session recording (asciinema format)

### Integration with Swift/AppKit/SwiftUI

- **AppKit:** `TerminalView` (NSView subclass). `LocalProcessTerminalView` connects to a Unix PTY.
- **UIKit:** `TerminalView` (UIView subclass) for iOS.
- **SwiftUI:** No first-class SwiftUI wrapper, but NSViewRepresentable wrapping is straightforward.
- **Integration method:** Swift Package Manager. Add the repo URL as a dependency.

### Known Apps Using SwiftTerm

| App | Description |
|-----|-------------|
| **Secure Shellfish** | Commercial SSH client for iOS |
| **La Terminal** | Commercial SSH client |
| **CodeEdit** | Open-source multi-platform code editor |
| **Pane** | Terminal multiplexer (tmux-like) |

### Known Issues Relevant to Tempest

- **Window resize with Claude Code** (issue #405, closed): Resizing the window smaller than initial size caused reflow problems with Claude Code and Gemini CLI. The reporter tried to fix it in a fork but found it required "more substantial underlying changes." Issue was closed (presumably fixed in recent releases).
- **Mouse selection under tmux** (issue #87, open): Mouse selection broken under tmux.
- **Buffer reflow produces duplicate lines when narrowing** (issue #494, open): Reflow issues when narrowing terminal.
- **68 open issues** total as of March 2026.

### Assessment

| Criterion | Rating | Notes |
|-----------|--------|-------|
| **Maturity** | High | 6+ years, commercial apps shipping with it, stable API. |
| **Neovim compatibility** | Good (with caveats) | True color and mouse work. No Kitty keyboard protocol. Reflow issues reported but being fixed. No specific Neovim test suite. |
| **AppKit/SwiftUI** | AppKit native, SwiftUI via wrapping | First-class AppKit NSView. SwiftUI requires NSViewRepresentable. |
| **License** | MIT | Permissive, no concerns. |
| **Maintenance** | Active | Single maintainer (Miguel de Icaza) with active release cadence. |
| **Rendering quality** | Good | CoreText default, optional Metal. Adequate for high-DPI but not as optimized as Ghostty's dedicated Metal renderer. |
| **Integration complexity** | Low | Standard SPM package, well-documented NSView API, straightforward to embed. |

### Risks

- Single maintainer (bus factor of 1, though Miguel de Icaza is highly reliable)
- Reflow bugs could affect Claude Code / Neovim experience on resize
- No Kitty keyboard protocol = some Neovim keybinding edge cases may not work
- Metal renderer is optional/experimental, CoreText default may be slower for 6K display

---

## 3. Rolling Your Own (NSTextView + PTY)

### What It Involves

Building a terminal emulator from scratch using:
- `NSTextView` or custom `NSView` for rendering
- `posix_openpt` / `forkpty` for pseudo-terminal management
- Manual VT100/xterm escape sequence parsing
- Custom input handling

### Why People Consider It

- Complete control over rendering and behavior
- No external dependencies
- Can tailor to exact needs

### Why It's a Bad Idea for Tempest

Terminal emulation is one of the most complex pieces of software to get right. The VT100/xterm specification has decades of accumulated behavior, edge cases, and de facto standards. Consider what you'd need to implement:

- **VT100/VT220/xterm escape sequences** -- hundreds of control sequences for cursor movement, colors, scrolling regions, character sets, etc.
- **24-bit color, 256-color, ANSI color** -- multiple color models with complex interaction
- **Mouse tracking** -- multiple protocols (X10, SGR, URxvt) with different coordinate encodings
- **Unicode/grapheme clusters** -- combining characters, zero-width joiners, emoji sequences, East Asian wide characters, bidirectional text
- **Text reflow** -- reflowing content when terminal is resized (this is notoriously hard; even SwiftTerm has open bugs here)
- **Sixel/Kitty graphics** -- image display protocols
- **Selection, copy/paste** -- interacting with mouse tracking, Unicode boundaries
- **Performance** -- rendering at 120fps on a 6K display with large scrollback buffers

Apple's own Terminal.app uses a private framework (`Terminal.framework`) that is not available to third-party developers. It took Apple years to build and it still lacks features like true color support (Terminal.app only recently got 256-color support).

SwiftTerm itself represents 6+ years and ~1000 commits of work by an expert developer, and it still has reflow bugs. Ghostty represents 15,000+ commits and multiple years of full-time work.

### Assessment

| Criterion | Rating | Notes |
|-----------|--------|-------|
| **Maturity** | N/A | Would take years to reach parity with existing options |
| **Neovim compatibility** | N/A | Would require implementing every protocol Neovim uses |
| **Integration complexity** | Very High | Months to years of development before usable |
| **Recommendation** | **Do not pursue** | Use an existing library |

---

## 4. Other Options

### xterm.js in WKWebView

**What:** Embed the JavaScript-based xterm.js terminal emulator in a WKWebView.

**Pros:**
- xterm.js is mature and battle-tested (powers VS Code's terminal)
- Large community and plugin ecosystem
- WebGL-based rendering addon for performance

**Cons:**
- Not native -- adds a web rendering layer (WKWebView) between your app and the terminal
- Latency: WKWebView adds input latency that is noticeable for Neovim use
- Memory overhead: Chromium/WebKit process per terminal
- PTY communication requires bridging JS <-> Swift via message handlers
- Defeats the purpose of building a native macOS app
- This is essentially what Electron apps (like Superset) do, which Tempest explicitly rejects

**Verdict:** Not recommended. If you wanted this approach, just use Electron.

### WezTerm

**What:** A Rust-based GPU-accelerated terminal emulator.

**Status:** WezTerm is a standalone terminal app, not an embeddable library. There is no public FFI or library API for embedding WezTerm's terminal emulation in another app. While theoretically possible to extract pieces via Rust FFI, this would be an unsupported, massive undertaking.

**Verdict:** Not a viable option for embedding.

### VimR's NvimView

**Repository:** https://github.com/qvacua/vimr

**What:** VimR is a Neovim GUI for macOS written in Swift. It includes an `NvimView` SwiftPM module (NSView subclass) that bundles everything needed to embed Neovim in a Cocoa app, including the Neovim binary itself.

**Relevance:** This is interesting but solves a different problem -- it embeds Neovim specifically (as a GUI, not a terminal). It would not work for running Claude Code CLI or arbitrary terminal programs. However, it validates that high-quality Neovim rendering in Swift/AppKit is achievable.

**Verdict:** Not applicable for general terminal emulation, but worth studying for Neovim-specific UI patterns.

### Alacritty

**What:** A Rust-based GPU-accelerated terminal emulator.

**Status:** Like WezTerm, Alacritty is a standalone app, not an embeddable library. Its VT parser (`vte` crate) is a separate Rust library, but you'd need to build everything else (rendering, input handling, PTY management) yourself.

**Verdict:** Not a viable option for embedding a complete terminal.

---

## Comparison Matrix

| Criterion | libghostty | SwiftTerm | Roll Your Own | xterm.js/WKWebView |
|-----------|-----------|-----------|---------------|-------------------|
| **Production readiness** | High (used by Ghostty, OrbStack, cmux, Commander) | High (used by Secure Shellfish, CodeEdit) | N/A | High (xterm.js), but not for native apps |
| **Neovim quality** | Excellent | Good | N/A | Good |
| **True color** | Yes (24-bit) | Yes (24-bit) | Must implement | Yes |
| **Mouse support** | Full (all protocols) | Yes (some open bugs) | Must implement | Yes |
| **Kitty keyboard protocol** | Yes | No | Must implement | No |
| **Unicode/emoji** | Excellent | Very good | Must implement | Good |
| **Synchronized rendering** | Yes | No | Must implement | No |
| **Metal GPU rendering** | Yes (native) | Optional | Must implement | No (WebGL) |
| **AppKit** | Yes | Yes (NSView) | Yes | Via WKWebView |
| **SwiftUI** | Yes | Via wrapping | Yes | Via wrapping |
| **License** | MIT | MIT | N/A | MIT |
| **Integration effort** | Medium (submodule + bridging header) | Low (SPM package) | Very High | Medium |
| **Maintenance** | Very active (large team + community) | Active (single maintainer) | Self | Active (Microsoft-backed) |
| **6K display readiness** | Yes (Metal) | Likely (Metal optional) | Unknown | No (WebView scaling) |
| **Ecosystem precedent** | 30+ apps, including direct Tempest competitors | 4-5 known apps | None | Electron apps |

---

## Recommendation

### Primary: libghostty

libghostty is the clear choice for Tempest. The reasoning:

1. **It's what the competitors use.** cmux, Commander, Supacode, and other AI coding agent orchestrators are all built on libghostty. This validates both the technical approach and the embedding workflow.

2. **Neovim compatibility is best-in-class.** Synchronized rendering, Kitty keyboard protocol, full mouse support, and Metal rendering make it the gold standard for Neovim in an embedded terminal.

3. **6K display readiness.** Native Metal rendering is purpose-built for high-DPI displays. No other option matches this for a 52" 6K workflow.

4. **The ecosystem provides blueprints.** cmux in particular is almost exactly the kind of app Tempest aims to be -- a Swift/AppKit app using libghostty with AI agent features. Its source code (AGPL-3.0) can be studied as a reference implementation.

5. **Long-term trajectory.** Ghostty's non-profit governance, MIT license, and active community mean libghostty will continue to improve. The planned stable C API and eventual Swift framework will only make integration easier.

### Risks to Mitigate

- **API instability:** Pin to a specific ghostty commit via git submodule. Use libghostty-spm if it stays current. Be prepared to update when APIs change.
- **Build complexity:** The Zig toolchain dependency is unusual. Ensure CI/CD can handle it. libghostty-spm's prebuilt xcframework may help.
- **No official documentation:** Study cmux, OpenOwl, and Ghostty's own macOS app code as reference implementations.

### Fallback: SwiftTerm

If libghostty proves too difficult to integrate or too unstable, SwiftTerm is a solid fallback:
- Much simpler integration (standard SPM package)
- Proven in commercial apps
- Acceptable Neovim support (though not as complete as libghostty)
- Could be swapped out for libghostty later if a stable Swift framework materializes

The risk with SwiftTerm is that it may not deliver the terminal quality needed for daily Neovim use on a 6K display, particularly around reflow, Kitty keyboard protocol, and Metal rendering performance.
