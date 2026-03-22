---
name: macos-ui-design
description: Expert macOS UI design guidance for making SwiftUI apps look polished and native. Use when the user asks to improve visual design, fix ugly UI, apply Apple HIG patterns, implement a design system, choose colors/typography/spacing, polish any macOS UI component (sidebar, toolbar, tabs, panes, sheets, status indicators), or make an app look more professional and Mac-native. Also use proactively when you notice hardcoded colors, inconsistent spacing, or non-semantic styling in SwiftUI code, even if the user hasn't explicitly asked about design.
---

# macOS UI Design Expert

Guidance for making macOS SwiftUI apps look polished, professional, and native.

## Before You Start

Read the relevant view files in the codebase before giving design advice. Understand the current patterns, then recommend specific improvements. General advice without reading the code is unhelpful — always ground recommendations in what actually exists.

## Core Principles

### 1. Respect the Platform

macOS apps should feel like macOS apps:
- Use system-provided materials, vibrancy, and semantic colors — not custom hex colors or hardcoded opacity values
- Follow established layout patterns (sidebar + detail, toolbar, split views)
- Support both light and dark mode through semantic colors — this happens automatically when you use the right APIs
- Use SF Pro and SF Mono (the system fonts) through semantic text styles
- Follow standard spacing metrics (multiples of 4pt)
- Use system controls rather than custom replacements

### 2. Visual Hierarchy Through Restraint

Professional apps achieve hierarchy through:
- **Typography weight and size** — not color variety
- **Spacing and grouping** — not borders and dividers everywhere
- **Foreground style levels** (`.primary`, `.secondary`, `.tertiary`) — not manual opacity values
- **Material backgrounds** (`.ultraThinMaterial`, `.regularMaterial`) — not hardcoded rgba

### 3. Consistency Over Creativity

Developer tools should be invisible — the UI should never draw attention to itself. Prioritize:
- Predictable layouts that match expectations from Xcode, Terminal, iTerm2
- Consistent spacing, alignment, and typography throughout
- Standard macOS control appearances
- Familiar keyboard shortcuts

## Semantic Colors

These are the building blocks. They adapt automatically to light/dark mode and window active state.

### Text and Foreground

| Style | Use For |
|-------|---------|
| `.primary` | Main text, active UI elements |
| `.secondary` | Supporting text, labels, inactive elements |
| `.tertiary` | Subtle hints, placeholder text |
| `.quaternary` | Barely visible, decorative elements |

Apply with `.foregroundStyle(.secondary)`, not `.foregroundColor(.gray)`.

### Backgrounds and Surfaces

| Color/Material | Use For |
|----------------|---------|
| `.background` | Default window background |
| `.quinary` | Very subtle surface differentiation (e.g., alternate row) |
| `.quaternary` | Slightly more visible surface |
| `.bar` | Standard toolbar/bar area |
| `.ultraThinMaterial` | Maximum vibrancy — floating overlays |
| `.thinMaterial` | Popovers, secondary panels |
| `.regularMaterial` | Sidebars, tab bars |

### Borders and Separators

| Color | Use For |
|-------|---------|
| `Color.separator` | Standard divider lines — adapts to both modes |
| `Color.accentColor` | Focus rings, selection — respects user's system accent preference |
| `Color(nsColor: .separatorColor)` | Alternative for AppKit contexts |

### Status Colors

| Color | Use For |
|-------|---------|
| `.green` | Running, active, success |
| `.orange` | Warning, exited, suspended (NOT `.yellow` — yellow is nearly invisible on light backgrounds) |
| `.red` | Error, destructive |
| `.secondary` | Idle, disabled (NOT `.gray` — `.secondary` adapts properly) |

## Typography

Use semantic text styles, not raw font sizes. They scale with accessibility settings and look correct at all display densities.

| Style | Size | Use For |
|-------|------|---------|
| `.title` | 20pt | Major view titles (rare in dense UIs) |
| `.title2` | 17pt | Dialog/sheet titles |
| `.title3` | 15pt | Section headers |
| `.headline` | 13pt bold | Emphasized labels, workspace names |
| `.body` | 13pt | Default text |
| `.subheadline` | 12pt | Tab labels, secondary UI text |
| `.caption` | 10pt | Small labels, metadata |
| `.caption2` | ~9pt | Smallest text — use sparingly |

For monospaced text (paths, code): `.font(.body.monospaced())` or `.font(.caption.monospaced())`

## Spacing

Use a consistent 4pt-based scale. Mixing arbitrary values (3, 5, 7, 10, 13...) is a major source of visual noise.

| Token | Value | Use For |
|-------|-------|---------|
| xxs | 2pt | Icon-to-text gaps within a single element |
| xs | 4pt | Tight internal padding |
| sm | 8pt | Standard internal padding |
| md | 12pt | Between related elements |
| lg | 16pt | Section padding |
| xl | 20pt | Major section gaps |
| xxl | 24pt | Dialog/sheet outer padding |

## Common Mistakes and Fixes

### `.border()` + `.cornerRadius()` = Clipping Artifacts

The `.border()` modifier draws outside the view's bounds and doesn't respect `.cornerRadius()`, creating square corners on the border.

```swift
// BAD — border doesn't clip to corner radius
.border(Color.blue, width: 2)
.cornerRadius(6)

// GOOD — strokeBorder renders inside the shape
.overlay(
    RoundedRectangle(cornerRadius: 6)
        .strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 2)
)
.clipShape(RoundedRectangle(cornerRadius: 6))
```

### Hardcoded White/Black Colors

`Color.white` and `Color.black` break in the opposite appearance mode. Always use semantic alternatives.

```swift
// BAD — invisible in light mode
Color.white.opacity(0.12)

// GOOD — adapts to both modes
Color.separator
```

### Hardcoded Blue Instead of Accent Color

Users choose their system accent color in System Settings. Hardcoding `.blue` ignores their preference.

```swift
// BAD — ignores user preference
Color.blue.opacity(0.4)

// GOOD — respects system accent color
Color.accentColor.opacity(0.4)
```

### Manual Opacity for Text Hierarchy

Don't use `.opacity(0.6)` on text — use foreground style levels which also adapt to accessibility settings.

```swift
// BAD
Text("Label").foregroundColor(.white).opacity(0.6)

// GOOD
Text("Label").foregroundStyle(.secondary)
```

## macOS-Specific Patterns

### Window Active State

Professional macOS apps dim their UI when the window loses focus. SwiftUI provides this automatically for system controls, but custom UI needs to opt in:

```swift
@Environment(\.controlActiveState) var controlActiveState

var body: some View {
    content
        .opacity(controlActiveState == .key ? 1.0 : 0.7)
}
```

### Materials and Vibrancy

macOS uses translucent materials for bars and overlays. These adapt to the content behind them and give the app a native feel:

```swift
.background(.regularMaterial)  // Sidebar, tab bars
.background(.bar)              // Toolbar areas
.background(.ultraThinMaterial) // Floating overlays
```

### Accent Color

Always use `Color.accentColor` instead of `Color.blue` for focus rings, selection highlights, and active states. This respects the user's system preference.

## Component Patterns

For detailed before/after code examples for specific components, read `references/swiftui-components.md`. It covers:

- **Tab bars** — lightweight native-feeling tab design
- **Pane dividers** — thin separators that expand on drag
- **Toolbars** — proper macOS toolbar patterns
- **Status badges** — capsule badges with semantic colors
- **Sidebar rows** — workspace rows with status indicators
- **Sheets/dialogs** — Apple-standard sheet layout
- **Error banners** — styled alerts with dismiss actions
- **Focus indicators** — accent-color stroke borders

## Design System Implementation

For apps with multiple views sharing the same styling, create a central design tokens file:

```swift
import SwiftUI

enum DS {
    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    enum Corner {
        static let sm: CGFloat = 4
        static let md: CGFloat = 6
        static let lg: CGFloat = 8
        static let xl: CGFloat = 12
    }
}
```

This is optional — for small apps, using the values directly is fine. The important thing is consistency, not abstraction.

## Audit Checklist

When reviewing a view file for design issues, check for:

1. Any `Color.white` or `Color.black` usage — replace with semantic colors
2. Any `.opacity(0.0X)` on backgrounds — likely should be a material or `.quinary`/`.quaternary`
3. Any `.border()` combined with `.cornerRadius()` — replace with `.overlay(RoundedRectangle.strokeBorder)`
4. Any `.font(.system(size: N))` — replace with semantic text styles
5. Any hardcoded `Color.blue` — should be `Color.accentColor`
6. Any `.yellow` for status — should be `.orange`
7. Any `.gray` for disabled/idle — should be `.secondary` foreground style
8. Inconsistent padding values — normalize to 4pt scale
9. Missing dark mode support — test by toggling appearance
10. Missing window active state handling for custom focus indicators

## Testing Visual Changes

After making design changes:
1. Test in both light and dark mode (System Settings > Appearance)
2. Test with the window active and inactive (click another app, then back)
3. Test with different system accent colors (System Settings > Appearance > Accent color)
4. Test with Increase Contrast enabled (System Settings > Accessibility > Display)
5. Use the `app-screenshot` skill to capture before/after comparisons

## Reference Apps

Study these apps for macOS-native design patterns:
- **Xcode** — Navigator sidebar, editor tabs, inspector panels
- **Terminal.app** — Clean, simple, system-native
- **Ghostty** — Modern terminal, minimal chrome, good tab design
- **iTerm2** — Dense but organized split/tab design
