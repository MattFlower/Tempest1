# Application Icon Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the Tempest arcade-inspired application icon to the macOS app.

**Architecture:** Save the approved SVG to a file, render it to a 1024x1024 PNG using `rsvg-convert`, create the asset catalog structure, update `project.yml` (XcodeGen), and regenerate the Xcode project.

**Tech Stack:** SVG, rsvg-convert (librsvg), XcodeGen, Xcode asset catalogs

---

### Task 1: Save the approved SVG

**Files:**
- Create: `Tempest/Assets.xcassets/AppIcon.appiconset/icon.svg`

The SVG is documented in the design spec at `docs/superpowers/specs/2026-03-22-application-icon-design.md`. Copy it exactly.

- [ ] **Step 1: Create the asset catalog directory structure**

```bash
mkdir -p Tempest/Assets.xcassets/AppIcon.appiconset
```

- [ ] **Step 2: Write the SVG file**

Create `Tempest/Assets.xcassets/AppIcon.appiconset/icon.svg` with this exact content:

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

---

### Task 2: Render the 1024x1024 PNG

**Files:**
- Read: `Tempest/Assets.xcassets/AppIcon.appiconset/icon.svg`
- Create: `Tempest/Assets.xcassets/AppIcon.appiconset/icon_1024.png`

**Prerequisite:** Task 1

- [ ] **Step 1: Render SVG to PNG using rsvg-convert**

```bash
rsvg-convert -w 1024 -h 1024 \
  Tempest/Assets.xcassets/AppIcon.appiconset/icon.svg \
  -o Tempest/Assets.xcassets/AppIcon.appiconset/icon_1024.png
```

- [ ] **Step 2: Verify the output**

```bash
file Tempest/Assets.xcassets/AppIcon.appiconset/icon_1024.png
```

Expected: `PNG image data, 1024 x 1024`

If `rsvg-convert` is not available, use ImageMagick as fallback:

```bash
magick -background none -size 1024x1024 \
  Tempest/Assets.xcassets/AppIcon.appiconset/icon.svg \
  Tempest/Assets.xcassets/AppIcon.appiconset/icon_1024.png
```

---

### Task 3: Create the asset catalog Contents.json files

**Files:**
- Create: `Tempest/Assets.xcassets/Contents.json`
- Create: `Tempest/Assets.xcassets/AppIcon.appiconset/Contents.json`

**Prerequisite:** Task 2

- [ ] **Step 1: Create the top-level asset catalog Contents.json**

Create `Tempest/Assets.xcassets/Contents.json`:

```json
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
```

- [ ] **Step 2: Create the AppIcon Contents.json**

Create `Tempest/Assets.xcassets/AppIcon.appiconset/Contents.json`:

```json
{
  "images" : [
    {
      "filename" : "icon_1024.png",
      "idiom" : "mac",
      "platform" : "macos",
      "size" : "512x512"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
```

---

### Task 4: Update project.yml and regenerate Xcode project

**Files:**
- Modify: `project.yml` (add asset catalog to Tempest target sources)
- Regenerated: `Tempest.xcodeproj/project.pbxproj`

**Prerequisite:** Task 3

The project uses XcodeGen (`project.yml`). The `sources` key for the Tempest target currently only includes `Tempest` (the source directory). XcodeGen automatically picks up `.xcassets` inside source directories, so no `project.yml` change should be needed — the asset catalog is already inside `Tempest/`.

However, we need to make sure the `ASSETCATALOG_COMPILER_APPICON_NAME` build setting is explicitly in `project.yml` (it's currently only in the generated pbxproj, which will be overwritten).

- [ ] **Step 1: Add the asset catalog build setting to project.yml**

In `project.yml`, under `targets.Tempest.settings.base`, add:

```yaml
ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
```

So the settings block becomes:

```yaml
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.tempest.Tempest
        MACOSX_DEPLOYMENT_TARGET: "14.0"
        SWIFT_VERSION: "6.0"
        CODE_SIGN_ENTITLEMENTS: Tempest/Tempest.entitlements
        GENERATE_INFOPLIST_FILE: YES
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
```

- [ ] **Step 2: Regenerate the Xcode project**

```bash
xcodegen generate
```

Expected: `⚙ Generating plists...` / `✅ Created project`

- [ ] **Step 3: Verify the project builds**

```bash
xcodebuild -scheme Tempest -configuration Debug build 2>&1 | tail -5
```

Expected: `** BUILD SUCCEEDED **`

---

### Task 5: Verify and commit

**Prerequisite:** Task 4

- [ ] **Step 1: Verify the icon is embedded in the built app**

Check that the icon was compiled into the app bundle:

```bash
ls -la ~/Library/Developer/Xcode/DerivedData/Tempest-*/Build/Products/Debug/Tempest.app/Contents/Resources/AppIcon.icns 2>/dev/null || \
ls -la ~/Library/Developer/Xcode/DerivedData/Tempest-*/Build/Products/Debug/Tempest.app/Contents/Resources/Assets.car 2>/dev/null
```

Expected: The `Assets.car` or `AppIcon.icns` file exists, confirming the icon was compiled into the app bundle.

- [ ] **Step 2: Commit all changes**

```bash
jj describe -m "feat: add Tempest application icon inspired by classic arcade game"
```
