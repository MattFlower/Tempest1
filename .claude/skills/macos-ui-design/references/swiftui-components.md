# SwiftUI Component Design Patterns

Detailed before/after code for common macOS UI components. Read the specific section relevant to the component you're improving.

## Table of Contents

1. [Tab Bars](#tab-bars)
2. [Pane Dividers](#pane-dividers)
3. [Focus Indicators / Pane Borders](#focus-indicators)
4. [Toolbars](#toolbars)
5. [Status Badges](#status-badges)
6. [Sidebar Rows](#sidebar-rows)
7. [Sheets and Dialogs](#sheets-and-dialogs)
8. [Error Banners](#error-banners)

---

## Tab Bars

Tab bars in terminal/workspace apps should feel lightweight — they exist to orient the user, not compete with the content area.

### Design Principles
- Tabs should be visually quiet when unselected, distinct when selected
- Close buttons appear on hover or selection only — not always visible
- Use `.subheadline` for tab labels — small enough to not dominate, large enough to read
- Selected state uses a material background, not a color change
- Status indicators (live/dead) are small dots, not badges

### Pattern

```swift
struct TabButton: View {
    let label: String
    let isAlive: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isAlive ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)

                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .opacity(isHovered || isSelected ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.clear))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
```

### Tab Bar Container

```swift
struct PaneTabBar: View {
    let tabs: [PaneTab]
    let selectedID: UUID?
    let onSelect: (UUID) -> Void
    let onClose: (UUID) -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tabs) { tab in
                        TabButton(
                            label: tab.displayName,
                            isAlive: tab.isAlive,
                            isSelected: tab.id == selectedID,
                            onSelect: { onSelect(tab.id) },
                            onClose: { onClose(tab.id) }
                        )
                    }
                }
                .padding(.horizontal, 4)
            }

            Spacer()

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
        }
        .padding(.vertical, 4)
        .background(.quinary)
    }
}
```

---

## Pane Dividers

Dividers between panes should be nearly invisible at rest (1pt) and expand when the user interacts with them. This matches Xcode's split behavior.

### Pattern

```swift
struct PaneDivider: View {
    let onDrag: (CGFloat) -> Void
    let onDragEnd: () -> Void

    @State private var isDragging = false
    @State private var isHovered = false

    var body: some View {
        Rectangle()
            .fill(isDragging ? Color.accentColor.opacity(0.6) : Color.separator)
            .frame(width: isDragging || isHovered ? 4 : 1)
            .padding(.vertical, 2)
            .contentShape(Rectangle().inset(by: -4)) // Larger hit target
            .onHover { hovering in
                isHovered = hovering
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture()
                    .onChanged { value in
                        isDragging = true
                        onDrag(value.translation.width)
                    }
                    .onEnded { _ in
                        isDragging = false
                        onDragEnd()
                    }
            )
            .animation(.easeInOut(duration: 0.15), value: isDragging)
            .animation(.easeInOut(duration: 0.15), value: isHovered)
    }
}
```

---

## Focus Indicators

Pane borders should use `.strokeBorder()` inside an `.overlay()` — never `.border()` with `.cornerRadius()`.

### Pattern

```swift
// Apply to a pane container
.overlay(
    RoundedRectangle(cornerRadius: 6)
        .strokeBorder(
            isFocused ? Color.accentColor.opacity(0.5) : Color.separator.opacity(0.5),
            lineWidth: isFocused ? 2 : 1
        )
)
.clipShape(RoundedRectangle(cornerRadius: 6))
```

For window active state awareness:

```swift
struct FocusablePane<Content: View>: View {
    let isFocused: Bool
    let content: Content

    @Environment(\.controlActiveState) var controlActiveState

    init(isFocused: Bool, @ViewBuilder content: () -> Content) {
        self.isFocused = isFocused
        self.content = content()
    }

    var body: some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(borderColor, lineWidth: isFocused ? 2 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var borderColor: Color {
        if controlActiveState != .key {
            return Color.separator.opacity(0.3)
        }
        return isFocused ? Color.accentColor.opacity(0.5) : Color.separator.opacity(0.5)
    }
}
```

---

## Toolbars

### Option A: Native SwiftUI Toolbar (Preferred)

```swift
.toolbar {
    ToolbarItemGroup(placement: .automatic) {
        Button("New Session", systemImage: "plus.message") { onNewSession() }
        Button("Resume", systemImage: "arrow.clockwise") { onResume() }
        Button("Shell", systemImage: "terminal") { onNewShell() }

        if hasPanes {
            Divider()
            Button("Split", systemImage: "rectangle.split.1x2") { onSplit() }
        }
    }
}
```

### Option B: Custom Toolbar (When More Control Needed)

```swift
struct WorkspaceToolbar: View {
    let workspace: TempestWorkspace
    let hasPanes: Bool
    let onNewSession: () -> Void
    let onResume: () -> Void
    let onNewShell: () -> Void
    let onSplit: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(workspace.name)
                .font(.headline)

            StatusBadge(status: workspace.status)

            Spacer()

            HStack(spacing: 4) {
                ToolbarIconButton(icon: "plus.message", label: "New Session", action: onNewSession)
                ToolbarIconButton(icon: "arrow.clockwise", label: "Resume", action: onResume)
                ToolbarIconButton(icon: "terminal", label: "Shell", action: onNewShell)

                if hasPanes {
                    Divider().frame(height: 16)
                    ToolbarIconButton(icon: "rectangle.split.1x2", label: "Split", action: onSplit)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct ToolbarIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body)
        }
        .buttonStyle(.borderless)
        .help(label) // Tooltip on hover
    }
}
```

---

## Status Badges

Small capsule-shaped badges for workspace status. Use semantic colors and keep them compact.

### Pattern

```swift
struct StatusBadge: View {
    let label: String
    let color: Color

    var body: some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}
```

### Usage with Status Enum

```swift
extension WorkspaceStatus {
    var badgeLabel: String {
        switch self {
        case .idle: return "IDLE"
        case .running: return "RUNNING"
        case .exited: return "EXITED"
        case .error: return "ERROR"
        }
    }

    var badgeColor: Color {
        switch self {
        case .idle: return .secondary
        case .running: return .green
        case .exited: return .orange  // NOT .yellow
        case .error: return .red
        }
    }
}

// Usage:
StatusBadge(label: status.badgeLabel, color: status.badgeColor)
```

---

## Sidebar Rows

Workspace entries in the sidebar. Keep them compact with aligned status indicators.

### Pattern

```swift
struct WorkspaceRow: View {
    let workspace: TempestWorkspace

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: workspace.status == .running ? "diamond.fill" : "diamond")
                .foregroundStyle(workspace.status == .running ? .green : .tertiary)
                .font(.caption)
                .frame(width: 16) // Fixed width for alignment

            Text(workspace.name)
                .lineLimit(1)

            Spacer()

            Circle()
                .fill(workspace.status.badgeColor)
                .frame(width: 6, height: 6)
                .opacity(workspace.status == .idle ? 0.5 : 1.0)
        }
        .padding(.vertical, 2)
    }
}
```

---

## Sheets and Dialogs

Follow Apple's standard sheet layout: icon/title header, content area, right-aligned action buttons with Cancel then primary.

### Pattern

```swift
struct NewWorkspaceSheet: View {
    let repoName: String
    @State private var name = ""
    @State private var isCreating = false
    let onCreate: (String) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 8) {
                Image(systemName: "plus.rectangle.on.folder")
                    .font(.system(size: 36))
                    .foregroundStyle(.secondary)

                Text("New Workspace")
                    .font(.title3.weight(.semibold))

                Text("Create a new workspace in \(repoName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)
            .padding(.bottom, 20)

            Divider()

            // Content
            VStack(alignment: .leading, spacing: 12) {
                TextField("Workspace name", text: $name)
                    .textFieldStyle(.roundedBorder)
            }
            .padding(20)

            Divider()

            // Actions — Cancel then Primary, right-aligned
            HStack {
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") { onCreate(name) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || isCreating)
            }
            .padding(20)
        }
        .frame(width: 400)
    }
}
```

---

## Error Banners

Dismissible error messages that sit above the content area. Use a subtle red tint, not a heavy red background.

### Pattern

```swift
struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)

            Text(message)
                .font(.callout)
                .lineLimit(2)

            Spacer()

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.red.opacity(0.2), lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }
}
```
