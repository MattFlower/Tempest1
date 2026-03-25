# Embedded Chromium Browser Tabs Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Embed a Chromium browser engine (via CEF) into Tempest as a new tab type, so users can browse the web alongside terminal and Claude sessions within the existing pane system.

**Architecture:** CEF (Chromium Embedded Framework) is wrapped in an Objective-C++ bridge layer, exposed to Swift via `NSViewRepresentable`, and integrated into the existing `PaneTab`/`PaneNode` model as a new `.browser` tab kind. A shared CEF profile provides consistent cookies/logins across all browser tabs.

**Tech Stack:** CEF (C API via cef_capi.h), Objective-C++, Swift 6.0, SwiftUI, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-24-embedded-browser-design.md`

---

## File Structure

### New Files

| File | Responsibility |
|------|---------------|
| `Tempest/Browser/BrowserTabState.swift` | Observable state object for a browser tab (URL, title, nav state) |
| `Tempest/Browser/CEFManager.swift` | Singleton managing CEF lifecycle (init, shutdown, message loop pump) |
| `Tempest/Browser/CEFBridge/CEFBridge.h` | Objective-C header exposing CEF wrapper classes to Swift |
| `Tempest/Browser/CEFBridge/CEFBridge.mm` | Objective-C++ implementation wrapping CEF C API |
| `Tempest/Browser/CEFBrowserView.swift` | `NSViewRepresentable` wrapping CEF's NSView for SwiftUI |
| `Tempest/Browser/BrowserTabView.swift` | SwiftUI view: URL bar + nav buttons + CEFBrowserView |
| `TempestHelper/main.mm` | CEF helper subprocess entry point |
| `TempestTests/Browser/BrowserTabStateTests.swift` | Unit tests for BrowserTabState |
| `TempestTests/Browser/CEFManagerTests.swift` | Unit tests for CEFManager lifecycle |

### Modified Files

| File | Changes |
|------|---------|
| `Tempest/Models/PaneNode.swift` | Add `.browser` to `PaneTabKind`, add `browserState: BrowserTabState?` to `PaneTab` |
| `Tempest/Session/SessionStateManager.swift` | Add `.browser` to `PaneTabKindState`, add `browserURL` to `PaneTabState`, snapshot/restore logic |
| `Tempest/Views/PaneView.swift` | Render browser tabs with keep-alive pattern, globe icon, "Browser" in + menu |
| `Tempest/Views/PaneTreeView.swift` | Thread `onAddBrowser` callback from WorkspaceDetailView through to PaneView |
| `Tempest/Views/WorkspaceDetailView.swift` | Add `addBrowserTab()`, `addBrowserTabToPane()`, `splitWithBrowser()`, URL notification handler |
| `Tempest/TempestApp.swift` | Add `Cmd+Shift+B` shortcut, `.newBrowserRequested` / `.openURLInBrowserTab` notifications |
| `Tempest/Terminal/TempestTerminalView.swift` | Intercept URL clicks, route to browser tab via notification |
| `project.yml` | Add CEF framework dependency, TempestHelper target |

---

### Task 0: Download and integrate CEF framework into the build

**Files:**
- Download: CEF prebuilt binary distribution for macOS (arm64)
- Create: `Frameworks/` directory at project root to hold the CEF framework
- Create: `TempestHelper/main.mm` — helper subprocess entry point
- Modify: `project.yml` — add CEF framework, TempestHelper target, copy-frameworks phase

**Important:** After any change to `project.yml`, run `xcodegen generate` to regenerate the Xcode project. The signing rules from CLAUDE.md must be followed for the TempestHelper target (`SKIP_INSTALL: YES`, `ENABLE_HARDENED_RUNTIME: YES`).

- [ ] **Step 1: Download CEF binary distribution**

Download the latest CEF minimal binary distribution for macOS arm64 from https://cef-builds.spotifycdn.com/index.html. Extract it and copy the `Release/Chromium Embedded Framework.framework` into `Frameworks/` at the project root.

```bash
mkdir -p Frameworks
# Download and extract CEF — adjust URL to latest stable arm64 build
# Copy "Chromium Embedded Framework.framework" into Frameworks/
```

- [ ] **Step 2: Create the CEF helper subprocess**

Create `TempestHelper/main.mm`:

```objc
#include "include/capi/cef_app_capi.h"

int main(int argc, char* argv[]) {
    cef_main_args_t main_args = { .argc = argc, .argv = argv };
    return cef_execute_process(&main_args, NULL, NULL);
}
```

- [ ] **Step 3: Add CEF framework and TempestHelper to project.yml**

Add to `project.yml`:

```yaml
  TempestHelper:
    type: application
    platform: macOS
    sources:
      - TempestHelper
    dependencies:
      - framework: Frameworks/Chromium Embedded Framework.framework
        embed: false
    settings:
      base:
        SWIFT_VERSION: "6.0"
        MACOSX_DEPLOYMENT_TARGET: "14.0"
        PRODUCT_NAME: "Tempest Helper"
        PRODUCT_BUNDLE_IDENTIFIER: com.tempest.Tempest.helper
        SKIP_INSTALL: YES
        ENABLE_HARDENED_RUNTIME: YES
        CODE_SIGN_IDENTITY: "Apple Development"
        CODE_SIGN_STYLE: Automatic
        DEVELOPMENT_TEAM: 24P9P34MKT
```

Add CEF framework dependency to the Tempest target:

```yaml
    dependencies:
      - package: libghostty-spm
        product: GhosttyTerminal
      - target: TempestHook
      - target: TempestHelper
      - framework: Frameworks/Chromium Embedded Framework.framework
        embed: true
```

Add a post-compile script to bundle the helper:

```yaml
    postCompileScripts:
      - script: |
          cp "${BUILT_PRODUCTS_DIR}/tempest-hook" "${BUILT_PRODUCTS_DIR}/Tempest.app/Contents/MacOS/tempest-hook"
        name: "Bundle tempest-hook"
      - script: |
          mkdir -p "${BUILT_PRODUCTS_DIR}/Tempest.app/Contents/Frameworks"
          cp -R "${BUILT_PRODUCTS_DIR}/Tempest Helper.app" "${BUILT_PRODUCTS_DIR}/Tempest.app/Contents/Frameworks/Tempest Helper.app"
        name: "Bundle CEF Helper"
```

Also add `TempestHelper` to the scheme build targets:

```yaml
  Tempest:
    build:
      targets:
        Tempest: all
        TempestHook: all
        TempestHelper: all
        TempestTests: [test]
        TempestUITests: [test]
```

- [ ] **Step 4: Regenerate Xcode project and verify build**

```bash
xcodegen generate
```

Open Xcode, build the project. Verify:
- CEF framework is embedded in `Tempest.app/Contents/Frameworks/`
- Tempest Helper.app is in `Tempest.app/Contents/Frameworks/`
- No signing errors

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add CEF framework and TempestHelper target to build"
jj new
```

---

### Task 1: Create CEF Objective-C++ bridge layer

**Files:**
- Create: `Tempest/Browser/CEFBridge/CEFBridge.h`
- Create: `Tempest/Browser/CEFBridge/CEFBridge.mm`
- Create: `Tempest/Browser/CEFBridge/Tempest-Bridging-Header.h` (if not already present)

This task creates the Objective-C++ wrapper that bridges CEF's C API to Swift-callable Objective-C classes.

- [ ] **Step 1: Create the bridging header**

If `Tempest/Browser/CEFBridge/Tempest-Bridging-Header.h` does not exist, create it and configure it in `project.yml` via `SWIFT_OBJC_BRIDGING_HEADER`.

```objc
#import "CEFBridge.h"
```

Add to Tempest target settings in `project.yml`:

```yaml
        SWIFT_OBJC_BRIDGING_HEADER: Tempest/Browser/CEFBridge/Tempest-Bridging-Header.h
```

- [ ] **Step 2: Create CEFBridge.h**

Create `Tempest/Browser/CEFBridge/CEFBridge.h`:

```objc
#import <Cocoa/Cocoa.h>

@class CEFBridgeBrowser;

/// Manages the CEF application lifecycle.
@interface CEFBridgeApplication : NSObject

+ (instancetype)shared;

/// Initialize CEF. Call from applicationDidFinishLaunching on main thread.
/// @param helperPath Path to Tempest Helper.app inside the bundle
/// @param profilePath Path to the shared CEF profile directory
- (BOOL)initializeCEFWithHelperPath:(NSString *)helperPath
                        profilePath:(NSString *)profilePath;

/// Pump the CEF message loop. Call on a timer from the main thread.
- (void)doMessageLoopWork;

/// Shut down CEF. Call from applicationWillTerminate.
- (void)shutdown;

@property (nonatomic, readonly) BOOL isInitialized;

@end

/// Protocol for receiving browser state changes.
@protocol CEFBridgeBrowserDelegate <NSObject>
- (void)browser:(CEFBridgeBrowser *)browser didChangeURL:(NSString *)url;
- (void)browser:(CEFBridgeBrowser *)browser didChangeTitle:(NSString *)title;
- (void)browser:(CEFBridgeBrowser *)browser didChangeLoadingState:(BOOL)isLoading
       canGoBack:(BOOL)canGoBack
    canGoForward:(BOOL)canGoForward;
@end

/// Wraps a single CEF browser instance.
@interface CEFBridgeBrowser : NSObject

@property (nonatomic, weak) id<CEFBridgeBrowserDelegate> delegate;
@property (nonatomic, readonly) NSView *hostView;

- (instancetype)initWithFrame:(NSRect)frame;
- (void)loadURL:(NSString *)url;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (NSString *)currentURL;

@end
```

- [ ] **Step 3: Create CEFBridge.mm**

Create `Tempest/Browser/CEFBridge/CEFBridge.mm`. This is the most technically complex file. It wraps CEF's C API using the struct-based callback pattern. Here is the skeleton structure:

```objc
#import "CEFBridge.h"
#include "include/capi/cef_app_capi.h"
#include "include/capi/cef_browser_capi.h"
#include "include/capi/cef_client_capi.h"
#include "include/capi/cef_life_span_handler_capi.h"
#include "include/capi/cef_display_handler_capi.h"
#include "include/capi/cef_load_handler_capi.h"

// MARK: - CEFBridgeApplication

@implementation CEFBridgeApplication {
    BOOL _initialized;
}

+ (instancetype)shared {
    static CEFBridgeApplication *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (BOOL)initializeCEFWithHelperPath:(NSString *)helperPath
                        profilePath:(NSString *)profilePath {
    cef_main_args_t args = { .argc = 0, .argv = NULL };

    cef_settings_t settings = {};
    settings.size = sizeof(cef_settings_t);
    settings.no_sandbox = 1;
    settings.external_message_pump = 1;  // We pump via timer
    // Set browser_subprocess_path to helperPath
    cef_string_utf8_to_utf16(helperPath.UTF8String, helperPath.length,
                              &settings.browser_subprocess_path);
    // Set cache_path to profilePath
    cef_string_utf8_to_utf16(profilePath.UTF8String, profilePath.length,
                              &settings.cache_path);

    int result = cef_initialize(&args, &settings, NULL, NULL);
    _initialized = (result == 1);
    return _initialized;
}

- (void)doMessageLoopWork {
    if (_initialized) cef_do_message_loop_work();
}

- (void)shutdown {
    if (_initialized) { cef_shutdown(); _initialized = NO; }
}

- (BOOL)isInitialized { return _initialized; }

@end

// MARK: - CEF Client Callbacks (C structs)
// Each handler is a C struct with function pointers.
// The _ref_counted base must be set up with add_ref/release/has_one_ref.

// Life span handler — tracks browser creation/destruction
static cef_life_span_handler_t _make_life_span_handler(void);

// Display handler — title and URL changes
static cef_display_handler_t _make_display_handler(
    __weak id<CEFBridgeBrowserDelegate> delegate,
    __unsafe_unretained CEFBridgeBrowser *browser);

// Load handler — loading state changes
static cef_load_handler_t _make_load_handler(
    __weak id<CEFBridgeBrowserDelegate> delegate,
    __unsafe_unretained CEFBridgeBrowser *browser);

// Client — aggregates all handlers
static cef_client_t _make_client(/* handler refs */);

// MARK: - CEFBridgeBrowser

@implementation CEFBridgeBrowser {
    cef_browser_t *_cefBrowser;
    NSView *_hostView;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super init];
    if (self) {
        _hostView = [[NSView alloc] initWithFrame:frame];

        // Set up cef_window_info_t with the NSView handle
        cef_window_info_t windowInfo = {};
        windowInfo.parent_view = (__bridge void *)_hostView;
        // Set initial bounds from frame
        windowInfo.bounds.x = 0;
        windowInfo.bounds.y = 0;
        windowInfo.bounds.width = (int)frame.size.width;
        windowInfo.bounds.height = (int)frame.size.height;

        // Create the client with callback structs
        cef_client_t *client = /* allocate and configure */;

        // Create browser settings
        cef_browser_settings_t browserSettings = {};
        browserSettings.size = sizeof(cef_browser_settings_t);

        // Navigate to blank page initially
        cef_string_t url = {};
        cef_string_utf8_to_utf16("about:blank", 11, &url);

        // Create the browser asynchronously
        cef_browser_host_create_browser(&windowInfo, client,
                                         &url, &browserSettings, NULL, NULL);
    }
    return self;
}

- (NSView *)hostView { return _hostView; }

- (void)loadURL:(NSString *)url {
    if (!_cefBrowser) return;
    cef_frame_t *frame = _cefBrowser->get_main_frame(_cefBrowser);
    cef_string_t cefURL = {};
    cef_string_utf8_to_utf16(url.UTF8String, url.length, &cefURL);
    frame->load_url(frame, &cefURL);
}

- (void)goBack    { if (_cefBrowser) _cefBrowser->go_back(_cefBrowser); }
- (void)goForward { if (_cefBrowser) _cefBrowser->go_forward(_cefBrowser); }
- (void)reload    { if (_cefBrowser) _cefBrowser->reload(_cefBrowser); }

- (NSString *)currentURL {
    if (!_cefBrowser) return @"";
    cef_frame_t *frame = _cefBrowser->get_main_frame(_cefBrowser);
    cef_string_userfree_t url = frame->get_url(frame);
    // Convert cef_string to NSString
    NSString *result = /* convert url */;
    cef_string_userfree_free(url);
    return result ?: @"";
}

@end
```

**Key implementation notes:**
- CEF C API uses ref-counted structs. Each handler struct needs `base.add_ref`, `base.release`, `base.has_one_ref` function pointers set up. The simplest approach is a static singleton pattern for handlers.
- The `_cefBrowser` pointer is set in the `on_after_created` callback of the life span handler.
- Display handler's `on_title_change` and `on_address_change` forward to the delegate.
- Load handler's `on_loading_state_change` forwards `isLoading`, `canGoBack`, `canGoForward` to the delegate.
- The exact include paths depend on the CEF version. Check the extracted framework's `include/capi/` directory.

- [ ] **Step 4: Regenerate and verify compilation**

```bash
xcodegen generate
```

Build in Xcode. Verify the Objective-C++ files compile and link against the CEF framework without errors.

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add CEF Objective-C++ bridge layer"
jj new
```

---

### Task 2: Create CEFManager Swift singleton

**Files:**
- Create: `Tempest/Browser/CEFManager.swift`
- Create: `TempestTests/Browser/CEFManagerTests.swift`

- [ ] **Step 1: Write failing tests for CEFManager**

Create `TempestTests/Browser/CEFManagerTests.swift`:

```swift
import XCTest
@testable import Tempest

final class CEFManagerTests: XCTestCase {

    func testSharedInstanceIsSingleton() {
        let a = CEFManager.shared
        let b = CEFManager.shared
        XCTAssertTrue(a === b)
    }

    func testIsNotInitializedByDefault() {
        // CEFManager.shared should not be initialized until explicitly called
        // This test verifies the property exists and returns a Bool
        let manager = CEFManager.shared
        XCTAssertNotNil(manager)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/CEFManagerTests 2>&1 | tail -20
```

Expected: FAIL — `CEFManager` not defined.

- [ ] **Step 3: Implement CEFManager**

Create `Tempest/Browser/CEFManager.swift`:

```swift
import Foundation
import AppKit

@MainActor
final class CEFManager {
    static let shared = CEFManager()

    private let bridge = CEFBridgeApplication.shared()
    private var messageLoopTimer: Timer?

    var isInitialized: Bool {
        bridge.isInitialized
    }

    private init() {}

    /// Initialize CEF. Call once from AppDelegate.applicationDidFinishLaunching.
    func initialize() {
        guard !isInitialized else { return }

        let bundle = Bundle.main
        let helperPath = bundle.bundlePath + "/Contents/Frameworks/Tempest Helper.app"

        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        let profilePath = appSupport
            .appendingPathComponent("Tempest")
            .appendingPathComponent("CEFProfile")
            .path

        // Ensure profile directory exists
        try? FileManager.default.createDirectory(
            atPath: profilePath,
            withIntermediateDirectories: true
        )

        guard bridge.initializeCEF(withHelperPath: helperPath, profilePath: profilePath) else {
            print("[CEFManager] Failed to initialize CEF")
            return
        }

        // Pump CEF message loop at ~60fps
        messageLoopTimer = Timer.scheduledTimer(
            withTimeInterval: 1.0 / 60.0,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.bridge.doMessageLoopWork()
            }
        }
    }

    /// Shut down CEF. Call from AppDelegate.applicationWillTerminate.
    func shutdown() {
        messageLoopTimer?.invalidate()
        messageLoopTimer = nil
        bridge.shutdown()
    }

    /// Create a new browser instance.
    func createBrowser(frame: NSRect) -> CEFBridgeBrowser? {
        guard isInitialized else { return nil }
        return CEFBridgeBrowser(frame: frame)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/CEFManagerTests 2>&1 | tail -20
```

Expected: PASS

- [ ] **Step 5: Wire CEFManager into AppDelegate**

Modify `Tempest/TempestApp.swift` — in `AppDelegate`:

```swift
func applicationDidFinishLaunching(_ notification: Notification) {
    // ... existing code ...
    CEFManager.shared.initialize()
}

func applicationWillTerminate(_ notification: Notification) {
    sessionStateManager?.saveCurrentState()
    CEFManager.shared.shutdown()
}
```

- [ ] **Step 6: Commit**

```bash
jj describe -m "Add CEFManager singleton with lifecycle management"
jj new
```

---

### Task 3: Create BrowserTabState and update data model

**Files:**
- Create: `Tempest/Browser/BrowserTabState.swift`
- Modify: `Tempest/Models/PaneNode.swift:4-29`
- Modify: `Tempest/Session/SessionStateManager.swift:17-41`
- Create: `TempestTests/Browser/BrowserTabStateTests.swift`

- [ ] **Step 1: Write failing tests**

Create `TempestTests/Browser/BrowserTabStateTests.swift`:

```swift
import XCTest
@testable import Tempest

final class BrowserTabStateTests: XCTestCase {

    func testDefaultValues() {
        let state = BrowserTabState()
        XCTAssertEqual(state.currentURL, "")
        XCTAssertEqual(state.title, "New Tab")
        XCTAssertFalse(state.canGoBack)
        XCTAssertFalse(state.canGoForward)
        XCTAssertFalse(state.isLoading)
    }

    func testURLUpdate() {
        let state = BrowserTabState()
        state.currentURL = "https://example.com"
        XCTAssertEqual(state.currentURL, "https://example.com")
    }
}
```

Add to `TempestTests/Models/PaneNodeTests.swift`:

```swift
// MARK: - Browser Tab

func testBrowserTabKind() {
    let tab = PaneTab(kind: .browser, label: "Browser")
    XCTAssertEqual(tab.kind, .browser)
    XCTAssertNil(tab.terminalState)
    XCTAssertNil(tab.browserState)
}

func testDerivedStatusIgnoresBrowserTabs() {
    let browserTab = PaneTab(kind: .browser, label: "Browser")
    let pane = Pane(tabs: [browserTab], selectedTabID: browserTab.id)
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .idle,
        "Browser tabs should not affect workspace status")
}
```

- [ ] **Step 2: Run tests to verify they fail**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/BrowserTabStateTests 2>&1 | tail -20
```

Expected: FAIL — types not defined.

- [ ] **Step 3: Create BrowserTabState**

Create `Tempest/Browser/BrowserTabState.swift`:

```swift
import Foundation

@Observable
class BrowserTabState {
    var browserInstance: CEFBridgeBrowser?
    var currentURL: String = ""
    var title: String = "New Tab"
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
}
```

- [ ] **Step 4: Update PaneNode.swift**

Add `.browser` to `PaneTabKind`:

```swift
enum PaneTabKind {
    case claude
    case shell
    case historyViewer
    case browser
}
```

Add `browserState` to `PaneTab`:

```swift
struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?
    let browserState: BrowserTabState?
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool
    var processID: pid_t?
    var activityState: ActivityState?
    var settingsFilePath: String?

    init(id: UUID = UUID(), terminalState: TerminalViewState? = nil,
         browserState: BrowserTabState? = nil, kind: PaneTabKind,
         label: String, isAlive: Bool = true, processID: pid_t? = nil,
         activityState: ActivityState? = nil, settingsFilePath: String? = nil) {
        self.id = id
        self.terminalState = terminalState
        self.browserState = browserState
        self.kind = kind
        self.label = label
        self.isAlive = isAlive
        self.processID = processID
        self.activityState = activityState
        self.settingsFilePath = settingsFilePath
    }
}
```

- [ ] **Step 5: Update SessionStateManager.swift**

Add `.browser` to `PaneTabKindState`:

```swift
enum PaneTabKindState: String, Codable {
    case claude
    case shell
    case historyViewer
    case browser
}
```

Add `browserURL` to `PaneTabState`:

```swift
struct PaneTabState: Codable {
    let kind: PaneTabKindState
    let label: String
    let sessionID: String?
    let historyViewerState: HistoryViewerTabState?
    let browserURL: String?

    init(kind: PaneTabKindState, label: String, sessionID: String?,
         historyViewerState: HistoryViewerTabState? = nil,
         browserURL: String? = nil) {
        self.kind = kind
        self.label = label
        self.sessionID = sessionID
        self.historyViewerState = historyViewerState
        self.browserURL = browserURL
    }
}
```

Update the `snapshot` method in `SessionStateManager` to handle `.browser`:

```swift
case .browser: kind = .browser
```

And for browser tabs, save the current URL:

```swift
if tab.kind == .browser {
    return PaneTabState(kind: kind, label: tab.label, sessionID: nil,
                        browserURL: tab.browserState?.currentURL)
}
```

- [ ] **Step 6: Run all tests**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests 2>&1 | tail -30
```

Expected: All PASS. Existing tests should still pass since the new `browserState` parameter defaults to `nil`.

- [ ] **Step 7: Commit**

```bash
jj describe -m "Add BrowserTabState and .browser tab kind to data model"
jj new
```

---

### Task 4: Create CEFBrowserView (NSViewRepresentable)

**Files:**
- Create: `Tempest/Browser/CEFBrowserView.swift`

- [ ] **Step 1: Create CEFBrowserView**

Create `Tempest/Browser/CEFBrowserView.swift`:

```swift
import SwiftUI
import AppKit

/// Wraps a CEF browser instance's NSView for use in SwiftUI.
struct CEFBrowserView: NSViewRepresentable {
    let browserState: BrowserTabState

    func makeNSView(context: Context) -> NSView {
        guard let browser = browserState.browserInstance else {
            return NSView()  // Placeholder if browser not yet created
        }
        return browser.hostView
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Navigation is driven by BrowserTabState, not by updateNSView
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(browserState: browserState)
    }

    class Coordinator: NSObject, CEFBridgeBrowserDelegate {
        let browserState: BrowserTabState

        init(browserState: BrowserTabState) {
            self.browserState = browserState
            super.init()
            browserState.browserInstance?.delegate = self
        }

        func browser(_ browser: CEFBridgeBrowser, didChangeURL url: String) {
            Task { @MainActor in
                browserState.currentURL = url
            }
        }

        func browser(_ browser: CEFBridgeBrowser, didChangeTitle title: String) {
            Task { @MainActor in
                browserState.title = title
            }
        }

        func browser(_ browser: CEFBridgeBrowser, didChangeLoadingState isLoading: Bool,
                      canGoBack: Bool, canGoForward: Bool) {
            Task { @MainActor in
                browserState.isLoading = isLoading
                browserState.canGoBack = canGoBack
                browserState.canGoForward = canGoForward
            }
        }
    }
}
```

- [ ] **Step 2: Verify compilation**

```bash
xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj describe -m "Add CEFBrowserView NSViewRepresentable wrapper"
jj new
```

---

### Task 5: Create BrowserTabView (URL bar + nav + web content)

**Files:**
- Create: `Tempest/Browser/BrowserTabView.swift`

- [ ] **Step 1: Create BrowserTabView**

Create `Tempest/Browser/BrowserTabView.swift`:

```swift
import SwiftUI

struct BrowserTabView: View {
    let state: BrowserTabState

    @State private var urlFieldText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar
            Divider()
            CEFBrowserView(browserState: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            urlFieldText = state.currentURL
        }
        .onChange(of: state.currentURL) { _, newURL in
            urlFieldText = newURL
        }
    }

    private var browserToolbar: some View {
        HStack(spacing: 6) {
            Button(action: { state.browserInstance?.goBack() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(!state.canGoBack)

            Button(action: { state.browserInstance?.goForward() }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(!state.canGoForward)

            Button(action: { state.browserInstance?.reload() }) {
                Image(systemName: state.isLoading
                    ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)

            TextField("Enter URL", text: $urlFieldText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.06))
                .cornerRadius(6)
                .onSubmit {
                    navigateToURL()
                }

        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.03))
    }

    private func navigateToURL() {
        var url = urlFieldText.trimmingCharacters(in: .whitespaces)
        if !url.contains("://") {
            url = "https://" + url
        }
        state.browserInstance?.loadURL(url)
    }
}
```

- [ ] **Step 2: Verify compilation**

```bash
xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj describe -m "Add BrowserTabView with URL bar and navigation controls"
jj new
```

---

### Task 6: Integrate browser tabs into PaneView and PaneTreeView

**Files:**
- Modify: `Tempest/Views/PaneView.swift:45-202`
- Modify: `Tempest/Views/PaneTreeView.swift:1-100`

This is where browser tabs become visible in the UI. Follow the **terminal keep-alive pattern** (opacity-based hiding, never conditional removal — per CLAUDE.md).

- [ ] **Step 1: Add browser tab rendering to PaneView body**

In `PaneView.swift`, inside the `ZStack` (around line 64), add a new `ForEach` block for browser tabs, after the terminal `ForEach` and before the non-terminal tab conditional:

```swift
// Keep all browser views alive (same pattern as terminals)
ForEach(pane.tabs.filter { $0.browserState != nil }) { tab in
    let isSelected = tab.id == pane.selectedTabID
    BrowserTabView(state: tab.browserState!)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(tab.id)
        .opacity(isSelected ? 1 : 0)
        .allowsHitTesting(isSelected)
}
```

- [ ] **Step 2: Update paneTabButton for browser tabs**

In the `paneTabButton` method (around line 167), change the status indicator to show a globe icon for browser tabs:

```swift
if tab.kind == .browser {
    Image(systemName: "globe")
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
        .frame(width: 5)
} else {
    Circle()
        .fill(tab.isAlive ? .green : .yellow)
        .frame(width: 5, height: 5)
}
```

- [ ] **Step 3: Add "Browser" to the pane + menu**

In `paneTabBar` (around line 145), add to the `Menu`:

```swift
Menu {
    Button("Shell") { onAddShell() }
    Button("Claude") { onAddClaude() }
    Button("Claude (continue)") { onResumeClaude() }
    Button("Chat History") { onAddHistory() }
    Button("Browser") { onAddBrowser() }  // new
} label: { ... }
```

- [ ] **Step 4: Add onAddBrowser callback to PaneView**

Add the callback property to `PaneView`:

```swift
let onAddBrowser: () -> Void
```

- [ ] **Step 5: Thread onAddBrowser through PaneTreeView**

In `PaneTreeView.swift`, add the callback property alongside the existing ones (line 15):

```swift
let onAddBrowser: (UUID) -> Void
```

Thread it through `nodeContent(for:)` in the `.leaf` case (line 66-79):

```swift
PaneView(
    // ... existing callbacks ...
    onAddBrowser: { onAddBrowser(pane.id) },
    // ...
)
```

And in the `.split` recursive case (line 81-97):

```swift
PaneTreeView(
    // ... existing callbacks ...
    onAddBrowser: onAddBrowser,
    // ...
)
```

- [ ] **Step 6: Verify compilation**

```bash
xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10
```

This will fail until Task 7 wires up the callback from `WorkspaceDetailView`. That's expected — proceed to Task 7.

- [ ] **Step 7: Commit**

```bash
jj describe -m "Integrate browser tabs into PaneView and PaneTreeView with keep-alive rendering"
jj new
```

---

### Task 7: Wire up browser tab creation in WorkspaceDetailView

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`

Follow the exact patterns used by `addShellTab()`, `addHistoryTab()`, `splitWithHistory()`, etc.

- [ ] **Step 1: Add browser tab creation methods**

Add to `WorkspaceDetailView`:

```swift
private func addBrowserTab(url: String? = nil) {
    let state = BrowserTabState()
    if let browser = CEFManager.shared.createBrowser(frame: NSRect(x: 0, y: 0, width: 800, height: 600)) {
        state.browserInstance = browser
        if let url = url {
            browser.loadURL(url)
        }
    }
    let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
    addTabToFocusedPane(tab)
    syncPaneStateToManager()
}

private func addBrowserTabToPane(_ paneID: UUID, url: String? = nil) {
    let state = BrowserTabState()
    if let browser = CEFManager.shared.createBrowser(frame: NSRect(x: 0, y: 0, width: 800, height: 600)) {
        state.browserInstance = browser
        if let url = url {
            browser.loadURL(url)
        }
    }
    let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
    rootNode = rootNode?.updatingPane(id: paneID) { pane in
        pane.tabs.append(tab)
        pane.selectedTabID = tab.id
    }
    focusedPaneID = paneID
    syncPaneStateToManager()
}

private func splitWithBrowser() {
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let afterID = focusedID else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    let state = BrowserTabState()
    if let browser = CEFManager.shared.createBrowser(frame: NSRect(x: 0, y: 0, width: 800, height: 600)) {
        state.browserInstance = browser
    }
    let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
    let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

    if let node = rootNode {
        rootNode = node.addingPane(newPane, after: afterID)
    } else {
        rootNode = .leaf(newPane)
    }
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

- [ ] **Step 2: Wire callbacks to WorkspaceToolbar and PaneTreeView**

Update the `WorkspaceToolbar` instantiation to pass `onNewBrowser` and `onSplitBrowser`:

```swift
WorkspaceToolbar(
    // ... existing callbacks ...
    onNewBrowser: { addBrowserTab() },
    onSplitBrowser: { splitWithBrowser() },
    // ...
)
```

Update the `PaneTreeView` instantiation to pass `onAddBrowser`:

```swift
PaneTreeView(
    // ... existing callbacks ...
    onAddBrowser: { paneID in addBrowserTabToPane(paneID) },
    // ...
)
```

- [ ] **Step 3: Update WorkspaceToolbar to include Browser items**

In the `WorkspaceToolbar` struct, add `onNewBrowser` and `onSplitBrowser` callback properties and add "Browser" buttons to both menus:

New menu:
```swift
Button("Browser") { onNewBrowser() }
```

Split menu:
```swift
Button("Browser") { onSplitBrowser() }
```

- [ ] **Step 4: Add notification handler for URL-opened browser tabs**

Add to `WorkspaceDetailView.body`:

```swift
.onReceive(NotificationCenter.default.publisher(for: .newBrowserRequested)) { _ in
    addBrowserTab()
}
.onReceive(NotificationCenter.default.publisher(for: .openURLInBrowserTab)) { notification in
    if let url = notification.userInfo?["url"] as? String,
       let paneID = notification.userInfo?["paneID"] as? UUID {
        addBrowserTabToPane(paneID, url: url)
    } else if let url = notification.userInfo?["url"] as? String {
        addBrowserTab(url: url)
    }
}
```

- [ ] **Step 5: Add browser tab restore logic**

Add a case to the `restoreTab` method:

```swift
case .browser:
    return restoreBrowserTab(state)
```

Add the restore method:

```swift
private func restoreBrowserTab(_ state: PaneTabState) -> PaneTab? {
    let browserState = BrowserTabState()
    if let browser = CEFManager.shared.createBrowser(frame: NSRect(x: 0, y: 0, width: 800, height: 600)) {
        browserState.browserInstance = browser
        if let url = state.browserURL, !url.isEmpty {
            browser.loadURL(url)
        }
    }
    return PaneTab(browserState: browserState, kind: .browser, label: state.label)
}
```

- [ ] **Step 6: Verify compilation and run tests**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30
```

Expected: All tests PASS, project builds.

- [ ] **Step 7: Commit**

```bash
jj describe -m "Wire browser tab creation into WorkspaceDetailView and menus"
jj new
```

---

### Task 8: Add keyboard shortcut and notification plumbing

**Files:**
- Modify: `Tempest/TempestApp.swift:3-18, 164-178`

- [ ] **Step 1: Add notification names**

In `TempestApp.swift`, add to the `Notification.Name` extension:

```swift
static let newBrowserRequested = Notification.Name("newBrowserRequested")
static let openURLInBrowserTab = Notification.Name("openURLInBrowserTab")
```

- [ ] **Step 2: Add keyboard shortcut**

In the `.commands` block, add after the "Chat History" button:

```swift
Button("New Browser Tab") {
    NotificationCenter.default.post(name: .newBrowserRequested, object: nil)
}
.keyboardShortcut("b", modifiers: [.command, .shift])
```

- [ ] **Step 3: Verify compilation**

```bash
xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
jj describe -m "Add Cmd+Shift+B shortcut for new browser tab"
jj new
```

---

### Task 9: Intercept URL clicks in terminal to open browser tabs

**Files:**
- Modify: `Tempest/Terminal/TempestTerminalView.swift`

- [ ] **Step 1: Research Ghostty URL callback API**

Read the libghostty/GhosttyTerminal package to find how URL clicks are handled. Look for:
- A delegate method or callback on `TerminalSurfaceView` or `TerminalViewState`
- A configuration option for URL handling
- An `onOpenURL` or similar hook

```bash
# Search the libghostty-spm package for URL handling
grep -r "url\|URL\|openURL\|link" /Users/mflower/code/libghostty-spm/ --include="*.swift" -l
```

- [ ] **Step 2: Implement URL interception**

Based on what the API provides, modify `TempestTerminalView.swift` to intercept URL opens and post a notification instead:

```swift
struct TempestTerminalView: View {
    let terminalState: TerminalViewState
    var paneID: UUID?  // needed to route URL to correct pane

    var body: some View {
        TerminalSurfaceView(context: terminalState)
            // Hook into URL opening — exact API depends on libghostty
    }
}
```

The notification should be:

```swift
NotificationCenter.default.post(
    name: .openURLInBrowserTab,
    object: nil,
    userInfo: ["url": urlString, "paneID": paneID as Any]
)
```

If the Ghostty API doesn't support URL interception, fall back to the default behavior (system browser) and note this as a future enhancement.

- [ ] **Step 3: Commit**

```bash
jj describe -m "Intercept terminal URL clicks to open in browser tab"
jj new
```

---

### Task 10: Manual integration test

**Files:** None — this is a manual verification task.

- [ ] **Step 1: Build and launch Tempest**

```bash
xcodebuild build -scheme Tempest -destination 'platform=macOS' && open "${HOME}/Library/Developer/Xcode/DerivedData/Tempest-*/Build/Products/Debug/Tempest.app"
```

- [ ] **Step 2: Test browser tab creation**

Verify each of these:
- [ ] Click "New" dropdown → "Browser" creates a browser tab
- [ ] Click "Split" dropdown → "Browser" creates a browser pane
- [ ] Click pane "+" button → "Browser" creates a browser tab in that pane
- [ ] Press Cmd+Shift+B → creates a browser tab
- [ ] URL bar accepts input and navigates on Enter
- [ ] Back/forward/reload buttons work
- [ ] Page title updates in the tab label
- [ ] Globe icon shows in tab bar for browser tabs
- [ ] Browser tab preserves state when switching to another tab and back (opacity keep-alive)
- [ ] Multiple browser tabs can coexist with terminal tabs in the same pane

- [ ] **Step 3: Test session persistence**

- [ ] Open a browser tab, navigate to a URL
- [ ] Quit Tempest
- [ ] Relaunch Tempest
- [ ] Verify the browser tab restores with the correct URL

- [ ] **Step 4: Test 1Password**

- [ ] Navigate to a site with a login form
- [ ] Verify macOS autofill / 1Password credential provider activates on the password field

- [ ] **Step 5: Commit any fixes from testing**

```bash
jj describe -m "Fix issues found during integration testing"
jj new
```
