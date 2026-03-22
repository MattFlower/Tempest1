# Tempest Application Icon Design

**Date**: 2026-03-22
**Status**: Approved

## Overview

The Tempest app icon is inspired by the classic Atari Tempest arcade game's playing field — the iconic tunnel viewed from above. The design uses a wireframe-with-glow aesthetic: bright blue neon lines on a dark background, with a small yellow tribute to the player's blaster.

## Design Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Style | Wireframe with glow | Retro geometry with modern polish; best of both worlds |
| Shape | Tempest Level 1 tunnel | Most recognizable shape; circular but with flattened bottom |
| Edges | Two only (outer + inner) | Matches the game's visual simplicity |
| Inner shape | True circle | Clean, distinct from the irregular outer polygon |
| Inner position | Center at ~2/3 down | Matches the game's perspective where the vanishing point is lower |
| Segments | 16 | Reduced from the game's count for cleaner icon readability |
| Segment spacing | Uneven — wider at top, narrower at bottom | Faithful to the original game |
| Color | Electric blue (#2222ff) with neon glow | Matches the game's blue vector lines |
| Player tribute | 3 yellow lines at bottom-center | Two adjacent radials + connecting outer edge; subtle nod to the game |
| Background | Dark radial gradient in macOS rounded-rect | Dark navy center fading to black edges; adds depth |
| Yellow treatment | Same stroke width and glow as blue lines | Keeps it subtle, not overpowering |

## Final SVG

This is the approved SVG. Use it directly to render the 1024x1024 icon PNG.

```svg
<svg viewBox="0 0 512 512" width="1024" height="1024" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <filter id="glow">
      <feGaussianBlur stdDeviation="2.5" result="blur"/>
      <feMerge>
        <feMergeNode in="blur"/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <filter id="glowStrong">
      <feGaussianBlur stdDeviation="4" result="blur"/>
      <feComposite in="blur" in2="blur" operator="over" result="blur2"/>
      <feMerge>
        <feMergeNode in="blur2"/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <radialGradient id="bgGrad" cx="50%" cy="60%" r="65%">
      <stop offset="0%" stop-color="#0a0a2e"/>
      <stop offset="45%" stop-color="#060618"/>
      <stop offset="100%" stop-color="#000000"/>
    </radialGradient>
    <radialGradient id="tunnelGlow" cx="50%" cy="60%" r="50%">
      <stop offset="0%" stop-color="#1111aa" stop-opacity="0.08"/>
      <stop offset="40%" stop-color="#080855" stop-opacity="0.04"/>
      <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
    </radialGradient>
    <clipPath id="iconClip">
      <rect width="512" height="512" rx="108" ry="108"/>
    </clipPath>
  </defs>
  <g clip-path="url(#iconClip)">
    <!-- Dark gradient background -->
    <rect width="512" height="512" fill="url(#bgGrad)"/>
    <rect width="512" height="512" fill="url(#tunnelGlow)"/>

    <!-- Outer polygon — 16 vertices, flattened bottom, uneven segment widths -->
    <polygon points="256,16 352,22 434,62 486,132 502,218 492,306 456,382 332,448 256,452 180,448 56,382 20,306 10,218 26,132 78,62 160,22"
             fill="none" stroke="#2222ff" stroke-width="2.5" filter="url(#glowStrong)"/>

    <!-- Inner circle — true circle, centered 2/3 down -->
    <circle cx="256" cy="307" r="40" fill="none" stroke="#2222ff" stroke-width="2.5" filter="url(#glowStrong)"/>

    <!-- Blue radial lines (14 of 16) -->
    <g stroke="#2222ff" stroke-width="2" filter="url(#glow)">
      <line x1="256" y1="16"  x2="256" y2="267"/>
      <line x1="352" y1="22"  x2="269" y2="269"/>
      <line x1="434" y1="62"  x2="280" y2="275"/>
      <line x1="486" y1="132" x2="288" y2="283"/>
      <line x1="502" y1="218" x2="294" y2="293"/>
      <line x1="492" y1="306" x2="296" y2="307"/>
      <line x1="456" y1="382" x2="293" y2="321"/>
      <line x1="180" y1="448" x2="237" y2="342"/>
      <line x1="56"  y1="382" x2="219" y2="321"/>
      <line x1="20"  y1="306" x2="216" y2="307"/>
      <line x1="10"  y1="218" x2="218" y2="293"/>
      <line x1="26"  y1="132" x2="224" y2="283"/>
      <line x1="78"  y1="62"  x2="232" y2="275"/>
      <line x1="160" y1="22"  x2="243" y2="269"/>
    </g>

    <!-- Yellow player tribute — 2 adjacent radials + connecting outer edge -->
    <g stroke="#ffff00" stroke-width="2" filter="url(#glow)">
      <line x1="332" y1="448" x2="275" y2="342"/>
      <line x1="256" y1="452" x2="256" y2="347"/>
      <line x1="332" y1="448" x2="256" y2="452"/>
    </g>
  </g>
</svg>
```

## Implementation

### What to create

1. **`Tempest/Assets.xcassets/`** — Asset catalog (does not exist yet)
2. **`Tempest/Assets.xcassets/AppIcon.appiconset/`** — App icon set
3. **`Tempest/Assets.xcassets/AppIcon.appiconset/icon_1024.png`** — 1024x1024 PNG rendered from the SVG above
4. **`Tempest/Assets.xcassets/AppIcon.appiconset/Contents.json`** — Standard macOS AppIcon manifest

### Rendering the PNG

Convert the SVG to a 1024x1024 PNG. The SVG viewBox is 512x512; set output dimensions to 1024x1024 for 2x resolution. Options:
- Use `rsvg-convert` (from `librsvg`): `rsvg-convert -w 1024 -h 1024 icon.svg -o icon_1024.png`
- Use a Swift script with `WKWebView` or `CGContext`
- Use Inkscape CLI: `inkscape --export-type=png --export-width=1024 icon.svg`

### Contents.json

```json
{
  "images": [
    {
      "filename": "icon_1024.png",
      "idiom": "mac",
      "platform": "macos",
      "size": "512x512"
    }
  ],
  "info": {
    "author": "xcode",
    "version": 1
  }
}
```

### Xcode project

The `Tempest.xcodeproj` needs to reference the new asset catalog. Add `Assets.xcassets` to the project's build target.

## Geometry Reference

For anyone needing to understand or modify the tunnel shape:

- **Outer polygon**: 16 vertices, clockwise from top-center. Wider angular spacing at top, narrower at bottom. Bottom ~5 vertices are nearly colinear (flattened).
- **Inner circle**: Center (256, 307) in the 512x512 viewBox. Radius 40. This is approximately 2/3 down the outer shape's vertical extent (top at y=16, bottom at y=452).
- **Radials**: 16 lines from each outer vertex to the corresponding point on the inner circle's circumference (computed by angle from circle center to outer vertex).
- **Yellow segment**: Outer vertices 8→9 (bottom-center-right), their radials, and the connecting outer edge.
