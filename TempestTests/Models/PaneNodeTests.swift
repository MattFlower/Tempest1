import XCTest
@testable import Tempest

final class PaneNodeTests: XCTestCase {

    // MARK: - Helper Factories

    private func makeTab(kind: PaneTabKind = .shell, label: String = "shell", isAlive: Bool = true) -> PaneTab {
        PaneTab(terminalState: nil, kind: kind, label: label, isAlive: isAlive)
    }

    private func makePane(tabs: [PaneTab] = [], selectedTabID: UUID? = nil) -> Pane {
        Pane(tabs: tabs, selectedTabID: selectedTabID)
    }

    // MARK: - allPanes

    func testAllPanesSingleLeaf() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        let result = node.allPanes
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, pane.id)
    }

    func testAllPanesSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2), .leaf(pane3)],
            ratios: [1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0]
        )

        let result = node.allPanes
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[0].id, pane1.id)
        XCTAssertEqual(result[1].id, pane2.id)
        XCTAssertEqual(result[2].id, pane3.id)
    }

    func testAllPanesNestedSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let innerSplit = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane2), .leaf(pane3)],
            ratios: [0.5, 0.5]
        )
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), innerSplit],
            ratios: [0.5, 0.5]
        )

        let result = node.allPanes
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[0].id, pane1.id)
        XCTAssertEqual(result[1].id, pane2.id)
        XCTAssertEqual(result[2].id, pane3.id)
    }

    // MARK: - findPane

    func testFindPaneInLeaf() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        XCTAssertNotNil(node.findPane(id: pane.id))
        XCTAssertNil(node.findPane(id: UUID()))
    }

    func testFindPaneInSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        XCTAssertEqual(node.findPane(id: pane1.id)?.id, pane1.id)
        XCTAssertEqual(node.findPane(id: pane2.id)?.id, pane2.id)
        XCTAssertNil(node.findPane(id: UUID()))
    }

    // MARK: - addingPane

    func testAddingPaneToLeafCreatesSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.leaf(pane1)

        let result = node.addingPane(pane2, after: pane1.id)

        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(ratios.count, 2)
            XCTAssertEqual(ratios[0], 0.5)
            XCTAssertEqual(ratios[1], 0.5)
            XCTAssertEqual(result.allPanes[0].id, pane1.id)
            XCTAssertEqual(result.allPanes[1].id, pane2.id)
        } else {
            XCTFail("Expected split node")
        }
    }

    func testAddingPaneToSplitAddsSibling() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let result = node.addingPane(pane3, after: pane1.id)

        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 3)
            XCTAssertEqual(ratios.count, 3)
            let expectedRatio = CGFloat(1.0 / 3.0)
            for ratio in ratios {
                XCTAssertEqual(ratio, expectedRatio, accuracy: 0.001)
            }
            // pane3 inserted after pane1
            XCTAssertEqual(result.allPanes[0].id, pane1.id)
            XCTAssertEqual(result.allPanes[1].id, pane3.id)
            XCTAssertEqual(result.allPanes[2].id, pane2.id)
        } else {
            XCTFail("Expected split node")
        }
    }

    func testAddingPaneWithNonexistentIDReturnsUnchanged() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.leaf(pane1)

        let result = node.addingPane(pane2, after: UUID())

        // Should remain a leaf since no matching pane was found
        if case .leaf(let p) = result {
            XCTAssertEqual(p.id, pane1.id)
        } else {
            XCTFail("Expected leaf node unchanged")
        }
    }

    // MARK: - addingPane(before:)

    func testAddingPaneBeforeLeafCreatesSplitWithNewFirst() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.leaf(pane1)

        let result = node.addingPane(pane2, before: pane1.id)

        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(ratios.count, 2)
            XCTAssertEqual(ratios[0], 0.5)
            XCTAssertEqual(ratios[1], 0.5)
            XCTAssertEqual(result.allPanes[0].id, pane2.id)
            XCTAssertEqual(result.allPanes[1].id, pane1.id)
        } else {
            XCTFail("Expected split node")
        }
    }

    func testAddingPaneBeforeSplitAddsSiblingToLeft() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let result = node.addingPane(pane3, before: pane2.id)

        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 3)
            XCTAssertEqual(ratios.count, 3)
            let expectedRatio = CGFloat(1.0 / 3.0)
            for ratio in ratios {
                XCTAssertEqual(ratio, expectedRatio, accuracy: 0.001)
            }
            XCTAssertEqual(result.allPanes[0].id, pane1.id)
            XCTAssertEqual(result.allPanes[1].id, pane3.id)
            XCTAssertEqual(result.allPanes[2].id, pane2.id)
        } else {
            XCTFail("Expected split node")
        }
    }

    func testAddingPaneBeforeNonexistentIDReturnsUnchanged() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.leaf(pane1)

        let result = node.addingPane(pane2, before: UUID())

        if case .leaf(let p) = result {
            XCTAssertEqual(p.id, pane1.id)
        } else {
            XCTFail("Expected leaf node unchanged")
        }
    }

    // MARK: - removingPane

    func testRemovingPaneFromLeafReturnsNil() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        let result = node.removingPane(id: pane.id)
        XCTAssertNil(result)
    }

    func testRemovingPaneFromTwoPaneSplitCollapsesToLeaf() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let result = node.removingPane(id: pane1.id)

        if case .leaf(let remaining) = result {
            XCTAssertEqual(remaining.id, pane2.id)
        } else {
            XCTFail("Expected leaf node after removing from 2-pane split")
        }
    }

    func testRemovingPaneFromThreePaneSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2), .leaf(pane3)],
            ratios: [1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0]
        )

        let result = node.removingPane(id: pane2.id)

        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(ratios[0], 0.5)
            XCTAssertEqual(ratios[1], 0.5)
            let panes = result!.allPanes
            XCTAssertEqual(panes[0].id, pane1.id)
            XCTAssertEqual(panes[1].id, pane3.id)
        } else {
            XCTFail("Expected split node with 2 children")
        }
    }

    func testRemovingNonexistentPaneReturnsUnchanged() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        let result = node.removingPane(id: UUID())
        XCTAssertNotNil(result)
        if case .leaf(let p) = result {
            XCTAssertEqual(p.id, pane.id)
        }
    }

    // MARK: - updatingPane

    func testUpdatingPaneModifiesTabs() {
        let tab = makeTab(kind: .shell, label: "zsh")
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)

        let newTab = makeTab(kind: .claude, label: "Claude")
        let result = node.updatingPane(id: pane.id) { p in
            p.tabs.append(newTab)
        }

        let updatedPane = result.findPane(id: pane.id)
        XCTAssertNotNil(updatedPane)
        XCTAssertEqual(updatedPane?.tabs.count, 2)
        XCTAssertEqual(updatedPane?.tabs[1].kind, .claude)
    }

    func testUpdatingPaneInSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let tab = makeTab(kind: .claude, label: "Claude")
        let result = node.updatingPane(id: pane2.id) { p in
            p.tabs.append(tab)
        }

        let updatedPane = result.findPane(id: pane2.id)
        XCTAssertEqual(updatedPane?.tabs.count, 1)
        XCTAssertEqual(updatedPane?.tabs[0].kind, .claude)

        // pane1 should be unchanged
        let unchangedPane = result.findPane(id: pane1.id)
        XCTAssertEqual(unchangedPane?.tabs.count, 0)
    }

    // MARK: - withRatios

    func testWithRatiosUpdatesSplitRatios() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let result = node.withRatios([0.3, 0.7])

        if case .split(_, _, let ratios) = result {
            XCTAssertEqual(ratios[0], 0.3)
            XCTAssertEqual(ratios[1], 0.7)
        } else {
            XCTFail("Expected split node")
        }
    }

    func testWithRatiosOnLeafReturnsLeaf() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        let result = node.withRatios([0.5, 0.5])
        if case .leaf(let p) = result {
            XCTAssertEqual(p.id, pane.id)
        } else {
            XCTFail("Expected leaf node unchanged")
        }
    }

    // MARK: - swappingPanes

    func testSwappingTwoSiblingsInFlatSplit() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2), .leaf(pane3)],
            ratios: [0.3, 0.4, 0.3]
        )

        let result = node.swappingPanes(pane1.id, pane2.id)

        let panes = result.allPanes
        XCTAssertEqual(panes.count, 3)
        XCTAssertEqual(panes[0].id, pane2.id)
        XCTAssertEqual(panes[1].id, pane1.id)
        XCTAssertEqual(panes[2].id, pane3.id)
        if case .split(_, _, let ratios) = result {
            XCTAssertEqual(ratios, [0.3, 0.4, 0.3])
        } else {
            XCTFail("Expected split node")
        }
    }

    func testSwappingAcrossNestedSplits() {
        let pane1 = makePane()
        let pane2 = makePane()
        let pane3 = makePane()
        let innerSplit = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane2), .leaf(pane3)],
            ratios: [0.5, 0.5]
        )
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), innerSplit],
            ratios: [0.4, 0.6]
        )

        let result = node.swappingPanes(pane1.id, pane2.id)

        let panes = result.allPanes
        XCTAssertEqual(panes.count, 3)
        XCTAssertEqual(panes[0].id, pane2.id)
        XCTAssertEqual(panes[1].id, pane1.id)
        XCTAssertEqual(panes[2].id, pane3.id)
        if case .split(_, _, let ratios) = result {
            XCTAssertEqual(ratios, [0.4, 0.6])
        } else {
            XCTFail("Expected split node")
        }
    }

    func testSwappingSameIDReturnsUnchanged() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let result = node.swappingPanes(pane1.id, pane1.id)

        let panes = result.allPanes
        XCTAssertEqual(panes.count, 2)
        XCTAssertEqual(panes[0].id, pane1.id)
        XCTAssertEqual(panes[1].id, pane2.id)
    }

    func testSwappingWithNonexistentIDReturnsUnchanged() {
        let pane1 = makePane()
        let pane2 = makePane()
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        let result = node.swappingPanes(pane1.id, UUID())

        let panes = result.allPanes
        XCTAssertEqual(panes.count, 2)
        XCTAssertEqual(panes[0].id, pane1.id)
        XCTAssertEqual(panes[1].id, pane2.id)
    }

    func testSwappingOnSingleLeafReturnsUnchanged() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        let result = node.swappingPanes(pane.id, UUID())

        if case .leaf(let p) = result {
            XCTAssertEqual(p.id, pane.id)
        } else {
            XCTFail("Expected leaf node unchanged")
        }
    }

    // MARK: - derivedWorkspaceStatus

    func testDerivedStatusRunningWithLiveClaude() {
        let tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)

        XCTAssertEqual(node.derivedWorkspaceStatus, .working)
    }

    func testDerivedStatusExitedWithDeadClaude() {
        let tab = makeTab(kind: .claude, label: "Claude", isAlive: false)
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)

        XCTAssertEqual(node.derivedWorkspaceStatus, .exited)
    }

    func testDerivedStatusIdleWithOnlyShells() {
        let tab = makeTab(kind: .shell, label: "zsh", isAlive: true)
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)

        XCTAssertEqual(node.derivedWorkspaceStatus, .idle)
    }

    func testDerivedStatusIdleWithNoTabs() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)

        XCTAssertEqual(node.derivedWorkspaceStatus, .idle)
    }

    func testDerivedStatusRunningAcrossMultiplePanes() {
        let shellTab = makeTab(kind: .shell, label: "zsh", isAlive: true)
        let deadClaudeTab = makeTab(kind: .claude, label: "Claude", isAlive: false)
        let liveClaudeTab = makeTab(kind: .claude, label: "Claude", isAlive: true)

        let pane1 = makePane(tabs: [shellTab, deadClaudeTab])
        let pane2 = makePane(tabs: [liveClaudeTab])
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        XCTAssertEqual(node.derivedWorkspaceStatus, .working)
    }

    func testDerivedStatusExitedWhenAllClaudeDead() {
        let deadClaude1 = makeTab(kind: .claude, label: "Claude", isAlive: false)
        let deadClaude2 = makeTab(kind: .claude, label: "Claude", isAlive: false)
        let shellTab = makeTab(kind: .shell, label: "zsh", isAlive: true)

        let pane1 = makePane(tabs: [deadClaude1, shellTab])
        let pane2 = makePane(tabs: [deadClaude2])
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        XCTAssertEqual(node.derivedWorkspaceStatus, .exited)
    }

    // MARK: - Pane Properties

    func testPaneHasLiveClaudeTab() {
        let liveClaudeTab = makeTab(kind: .claude, label: "Claude", isAlive: true)
        let shellTab = makeTab(kind: .shell, label: "zsh", isAlive: true)
        let pane = makePane(tabs: [shellTab, liveClaudeTab])

        XCTAssertTrue(pane.hasLiveClaudeTab)
        XCTAssertTrue(pane.hasAnyClaudeTab)
    }

    func testPaneHasNoLiveClaudeTab() {
        let deadClaudeTab = makeTab(kind: .claude, label: "Claude", isAlive: false)
        let pane = makePane(tabs: [deadClaudeTab])

        XCTAssertFalse(pane.hasLiveClaudeTab)
        XCTAssertTrue(pane.hasAnyClaudeTab)
    }

    func testPaneHasNoClaudeTab() {
        let shellTab = makeTab(kind: .shell, label: "zsh", isAlive: true)
        let pane = makePane(tabs: [shellTab])

        XCTAssertFalse(pane.hasLiveClaudeTab)
        XCTAssertFalse(pane.hasAnyClaudeTab)
    }

    func testPaneSelectedTab() {
        let tab1 = makeTab(kind: .shell, label: "zsh")
        let tab2 = makeTab(kind: .claude, label: "Claude")
        let pane = makePane(tabs: [tab1, tab2], selectedTabID: tab2.id)

        XCTAssertEqual(pane.selectedTab?.id, tab2.id)
        XCTAssertEqual(pane.selectedTab?.kind, .claude)
    }

    func testPaneSelectedTabNilWhenNoSelection() {
        let tab = makeTab(kind: .shell, label: "zsh")
        let pane = makePane(tabs: [tab])

        XCTAssertNil(pane.selectedTab)
    }

    func testPaneSelectedTabNilWhenIDMismatch() {
        let tab = makeTab(kind: .shell, label: "zsh")
        let pane = makePane(tabs: [tab], selectedTabID: UUID())

        XCTAssertNil(pane.selectedTab)
    }

    // MARK: - PaneTab processID

    func testPaneTabDefaultProcessIDIsNil() {
        let tab = makeTab(kind: .shell, label: "zsh")
        XCTAssertNil(tab.processID)
    }

    func testPaneTabWithProcessID() {
        var tab = makeTab(kind: .claude, label: "Claude")
        tab.processID = 12345
        XCTAssertEqual(tab.processID, 12345)
    }

    // MARK: - PaneNode Identity

    func testLeafIDMatchesPaneID() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.id, pane.id)
    }

    func testSplitIDIsIndependent() {
        let splitID = UUID()
        let pane = makePane()
        let node = PaneNode.split(id: splitID, children: [.leaf(pane)], ratios: [1.0])
        XCTAssertEqual(node.id, splitID)
        XCTAssertNotEqual(node.id, pane.id)
    }

    // MARK: - History Viewer Tab

    func testHistoryViewerTabKind() {
        let tab = PaneTab(kind: .historyViewer, label: "History")
        XCTAssertEqual(tab.kind, .historyViewer)
        XCTAssertNil(tab.terminalState)
    }

    func testDerivedStatusIgnoresHistoryViewerTabs() {
        let historyTab = PaneTab(kind: .historyViewer, label: "History")
        let pane = Pane(tabs: [historyTab], selectedTabID: historyTab.id)
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .idle, "History viewer tabs should not affect workspace status")
    }

    func testMarkdownViewerTabKind() {
        let tab = PaneTab(kind: .markdownViewer, label: "README.md", markdownFilePath: "/tmp/README.md")
        XCTAssertEqual(tab.kind, .markdownViewer)
        XCTAssertNil(tab.terminalState)
        XCTAssertEqual(tab.markdownFilePath, "/tmp/README.md")
    }

    func testDerivedStatusIgnoresMarkdownViewerTabs() {
        let mdTab = PaneTab(kind: .markdownViewer, label: "README.md", markdownFilePath: "/tmp/README.md")
        let pane = Pane(tabs: [mdTab], selectedTabID: mdTab.id)
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .idle, "Markdown viewer tabs should not affect workspace status")
    }

    // MARK: - Activity-Aware Derived Status

    func testDerivedStatusWorkingFromActivityState() {
        var tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
        tab.activityState = .working
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .working)
    }

    func testDerivedStatusNeedsInputFromActivityState() {
        var tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
        tab.activityState = .needsInput
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .needsInput)
    }

    func testDerivedStatusIdleFromActivityState() {
        var tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
        tab.activityState = .idle
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .idle)
    }

    func testDerivedStatusAggregatesMultipleActivityStates() {
        var tab1 = makeTab(kind: .claude, label: "Claude 1", isAlive: true)
        tab1.activityState = .working
        var tab2 = makeTab(kind: .claude, label: "Claude 2", isAlive: true)
        tab2.activityState = .needsInput
        let pane1 = makePane(tabs: [tab1])
        let pane2 = makePane(tabs: [tab2])
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )
        XCTAssertEqual(node.derivedWorkspaceStatus, .needsInput)
    }

    func testDerivedStatusFallsBackToWorkingWithoutActivityState() {
        let tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
        let pane = makePane(tabs: [tab])
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .working)
    }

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

    // MARK: - movingTab (same-pane reorder)

    func testMovingTabReorderWithinPane() {
        let tab1 = makeTab(kind: .shell, label: "Shell 1")
        let tab2 = makeTab(kind: .shell, label: "Shell 2")
        let tab3 = makeTab(kind: .shell, label: "Shell 3")
        let pane = makePane(tabs: [tab1, tab2, tab3], selectedTabID: tab1.id)
        let node = PaneNode.leaf(pane)

        // Move tab1 from index 0 to index 2
        let result = node.movingTab(tab1.id, from: pane.id, to: pane.id, atIndex: 2)

        let updatedPane = result?.findPane(id: pane.id)
        XCTAssertNotNil(updatedPane)
        XCTAssertEqual(updatedPane?.tabs.count, 3)
        XCTAssertEqual(updatedPane?.tabs[0].id, tab2.id)
        XCTAssertEqual(updatedPane?.tabs[1].id, tab3.id)
        XCTAssertEqual(updatedPane?.tabs[2].id, tab1.id)
        XCTAssertEqual(updatedPane?.selectedTabID, tab1.id)
    }

    func testMovingTabReorderToBeginning() {
        let tab1 = makeTab(kind: .shell, label: "Shell 1")
        let tab2 = makeTab(kind: .shell, label: "Shell 2")
        let tab3 = makeTab(kind: .shell, label: "Shell 3")
        let pane = makePane(tabs: [tab1, tab2, tab3], selectedTabID: tab2.id)
        let node = PaneNode.leaf(pane)

        // Move tab3 to index 0
        let result = node.movingTab(tab3.id, from: pane.id, to: pane.id, atIndex: 0)

        let updatedPane = result?.findPane(id: pane.id)
        XCTAssertEqual(updatedPane?.tabs[0].id, tab3.id)
        XCTAssertEqual(updatedPane?.tabs[1].id, tab1.id)
        XCTAssertEqual(updatedPane?.tabs[2].id, tab2.id)
    }

    // MARK: - movingTab (cross-pane)

    func testMovingTabCrossPaneSourceRetainsTabs() {
        let tab1 = makeTab(kind: .shell, label: "Shell 1")
        let tab2 = makeTab(kind: .shell, label: "Shell 2")
        let tab3 = makeTab(kind: .claude, label: "Claude")
        let pane1 = makePane(tabs: [tab1, tab2], selectedTabID: tab1.id)
        let pane2 = makePane(tabs: [tab3], selectedTabID: tab3.id)
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        // Move tab1 from pane1 to pane2 at index 0
        let result = node.movingTab(tab1.id, from: pane1.id, to: pane2.id, atIndex: 0)

        XCTAssertNotNil(result)
        let updatedPane1 = result?.findPane(id: pane1.id)
        XCTAssertEqual(updatedPane1?.tabs.count, 1)
        XCTAssertEqual(updatedPane1?.tabs[0].id, tab2.id)

        let updatedPane2 = result?.findPane(id: pane2.id)
        XCTAssertEqual(updatedPane2?.tabs.count, 2)
        XCTAssertEqual(updatedPane2?.tabs[0].id, tab1.id)
        XCTAssertEqual(updatedPane2?.tabs[1].id, tab3.id)
        XCTAssertEqual(updatedPane2?.selectedTabID, tab1.id)
    }

    func testMovingTabCrossPaneSourceBecomesEmpty() {
        let tab1 = makeTab(kind: .shell, label: "Shell")
        let tab2 = makeTab(kind: .claude, label: "Claude")
        let pane1 = makePane(tabs: [tab1], selectedTabID: tab1.id)
        let pane2 = makePane(tabs: [tab2], selectedTabID: tab2.id)
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        // Move the only tab from pane1 to pane2 — pane1 should be removed
        let result = node.movingTab(tab1.id, from: pane1.id, to: pane2.id, atIndex: 1)

        XCTAssertNotNil(result)
        // pane1 should be gone, split should collapse to leaf
        XCTAssertNil(result?.findPane(id: pane1.id))
        if case .leaf(let remaining) = result {
            XCTAssertEqual(remaining.id, pane2.id)
            XCTAssertEqual(remaining.tabs.count, 2)
            XCTAssertEqual(remaining.tabs[0].id, tab2.id)
            XCTAssertEqual(remaining.tabs[1].id, tab1.id)
        } else {
            XCTFail("Expected collapse to leaf after removing empty source pane")
        }
    }

    func testMovingTabInvalidTabIDReturnsSelf() {
        let tab1 = makeTab(kind: .shell, label: "Shell")
        let pane = makePane(tabs: [tab1], selectedTabID: tab1.id)
        let node = PaneNode.leaf(pane)

        let result = node.movingTab(UUID(), from: pane.id, to: pane.id, atIndex: 0)

        if case .leaf(let p) = result {
            XCTAssertEqual(p.id, pane.id)
            XCTAssertEqual(p.tabs.count, 1)
        } else {
            XCTFail("Expected unchanged leaf")
        }
    }

    func testMovingTabCrossPaneSelectsLastTabInSource() {
        let tab1 = makeTab(kind: .shell, label: "Shell 1")
        let tab2 = makeTab(kind: .shell, label: "Shell 2")
        let tab3 = makeTab(kind: .claude, label: "Claude")
        let pane1 = makePane(tabs: [tab1, tab2], selectedTabID: tab1.id)
        let pane2 = makePane(tabs: [tab3], selectedTabID: tab3.id)
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        // Move the selected tab from pane1
        let result = node.movingTab(tab1.id, from: pane1.id, to: pane2.id, atIndex: 0)

        let updatedPane1 = result?.findPane(id: pane1.id)
        XCTAssertEqual(updatedPane1?.selectedTabID, tab2.id,
            "Source pane should select last remaining tab after move")
    }

    func testMovingTabClampedIndex() {
        let tab1 = makeTab(kind: .shell, label: "Shell")
        let tab2 = makeTab(kind: .claude, label: "Claude")
        let pane1 = makePane(tabs: [tab1], selectedTabID: tab1.id)
        let pane2 = makePane(tabs: [tab2], selectedTabID: tab2.id)
        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        // Move with an out-of-bounds index — should clamp
        let result = node.movingTab(tab1.id, from: pane1.id, to: pane2.id, atIndex: 99)

        let updatedPane2 = result?.findPane(id: pane2.id)
        XCTAssertEqual(updatedPane2?.tabs.count, 2)
        XCTAssertEqual(updatedPane2?.tabs[1].id, tab1.id, "Tab should be appended when index exceeds count")
    }
}
