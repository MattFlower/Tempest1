---
name: app-screenshot
description: Take a screenshot of the running Tempest macOS app window for visual inspection and UI debugging. Use whenever the user asks to "see the app", "check the UI", "take a screenshot", "what does it look like", "show me the window", or any request requiring visual verification of the running application. Also use proactively after making UI changes to verify they look correct, before and after refactoring to compare results, and when debugging layout or visual issues.
---

# Tempest App Screenshot

Capture and analyze screenshots of the running Tempest macOS application window.

## Core Workflow

### Step 1: Find the Tempest Window ID

Use a Swift one-liner to query CoreGraphics for Tempest's main window. This finds the first normal-layer window with a non-empty title, which is the main app window (not auxiliary windows like menubars).

```bash
WINDOW_ID=$(swift -e '
import CoreGraphics
let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
let main = windows.first(where: {
    ($0["kCGWindowOwnerName"] as? String) == "Tempest"
    && ($0["kCGWindowLayer"] as? Int) == 0
    && !(($0["kCGWindowName"] as? String) ?? "").isEmpty
})
if let wid = main?["kCGWindowNumber"] as? Int { print(wid) }
else { print("NOT_FOUND") }
' 2>/dev/null)
```

### Step 2: Capture the Window

```bash
screencapture -l "$WINDOW_ID" -o -x /tmp/tempest_screenshot.png
```

Flags: `-l` captures a specific window by ID, `-o` excludes the window shadow, `-x` suppresses the screenshot sound.

### Step 3: Read and Analyze

Use the Read tool to view the screenshot. It supports PNG and JPG natively.

```
Read /tmp/tempest_screenshot.png
```

### Complete One-Shot Command

For convenience, the full pipeline in a single bash invocation:

```bash
WINDOW_ID=$(swift -e '
import CoreGraphics
let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
let main = windows.first(where: {
    ($0["kCGWindowOwnerName"] as? String) == "Tempest"
    && ($0["kCGWindowLayer"] as? Int) == 0
    && !(($0["kCGWindowName"] as? String) ?? "").isEmpty
})
if let wid = main?["kCGWindowNumber"] as? Int { print(wid) }
else { print("NOT_FOUND") }
' 2>/dev/null) && \
if [ "$WINDOW_ID" = "NOT_FOUND" ] || [ -z "$WINDOW_ID" ]; then
    echo "ERROR: Tempest window not found. Is the app running?"
else
    screencapture -l "$WINDOW_ID" -o -x /tmp/tempest_screenshot.png && \
    echo "Screenshot saved to /tmp/tempest_screenshot.png"
fi
```

Then read it:
```
Read /tmp/tempest_screenshot.png
```

## When to Use

- After making UI changes, to verify they look correct
- When the user asks "what does it look like" or "show me the app"
- To debug layout issues, spacing, color, or visual regressions
- Before and after UI refactoring to compare results
- When diagnosing user-reported visual bugs

## Error Handling

### Tempest is not running

If `WINDOW_ID` is `NOT_FOUND`, tell the user:
> Tempest does not appear to be running. Please launch the app and try again.

### Window is minimized

A minimized window may produce a blank or all-black capture. If the screenshot appears empty, suggest the user restore the window from the Dock.

### Multiple Tempest windows

To list all Tempest windows and capture a specific one:

```bash
swift -e '
import CoreGraphics
let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
let tempest = windows.filter {
    ($0["kCGWindowOwnerName"] as? String) == "Tempest"
    && ($0["kCGWindowLayer"] as? Int) == 0
}
for w in tempest {
    let wid = w["kCGWindowNumber"] as? Int ?? 0
    let name = w["kCGWindowName"] as? String ?? "(unnamed)"
    let b = w["kCGWindowBounds"] as? [String: Any] ?? [:]
    let width = b["Width"] as? Int ?? 0
    let height = b["Height"] as? Int ?? 0
    print("ID: \(wid)  Name: \(name)  Size: \(width)x\(height)")
}
'
```

Then capture a specific window: `screencapture -l <SPECIFIC_ID> -o -x /tmp/tempest_screenshot.png`

### Screen recording permission denied

If `screencapture` produces a zero-byte file, the terminal lacks Screen Recording permission. Direct the user to:
> System Settings > Privacy & Security > Screen Recording — grant permission to your terminal app.

## Before/After Comparison

When making UI changes, capture a "before" first:

```bash
# Before changes
screencapture -l "$WINDOW_ID" -o -x /tmp/tempest_before.png

# ... make changes, rebuild, wait for reload ...

# After changes
WINDOW_ID=$(swift -e '...' 2>/dev/null)  # re-fetch in case window ID changed
screencapture -l "$WINDOW_ID" -o -x /tmp/tempest_after.png
```

Then read both images to compare.

## Cropping to a Region

To zoom into a specific part of the UI (sidebar, toolbar, tab bar), capture the full window then crop with `sips`:

```bash
# Crop: --cropOffset Y X --cropToHeightWidth H W
sips --cropOffset 0 0 --cropToHeightWidth 600 250 /tmp/tempest_screenshot.png --out /tmp/tempest_sidebar.png
```

## Technical Notes

- The Swift one-liner compiles in under 1 second on Apple Silicon
- Do NOT use `import Quartz` in Python — the module is not available on this system
- `screencapture -l` works even when the window is partially behind other windows
- Screenshots are captured at Retina resolution on HiDPI displays (2x pixels)
- CGWindowList requires no special entitlements; `screencapture` needs Screen Recording permission
- Do NOT use `-i` (interactive mode) — it requires manual mouse selection
- Always use `-x` to suppress the screenshot sound
- Clean up `/tmp/tempest_*.png` files after analysis to avoid accumulation
