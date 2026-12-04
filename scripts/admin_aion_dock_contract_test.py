from pathlib import Path
s=Path('PurePetsAdmin/App/AdminAppShell.swift').read_text()
dock=s[s.index('struct V6GlobalTabBar: View'):s.index('// MARK: - Shared shell interaction style')]
assert 'AION — Workspace Dock' in dock, 'AION workspace dock is missing'
assert 'AIONDockSelectionPlate' in dock, 'Selected workspace needs a distinctive semantic surface'
assert 'AIONDockLayout' in dock, 'Responsive layout policy must be explicit'
assert 'accessibilityIdentifier("admin.dock.' in dock
assert 'matchedGeometryEffect' in dock
assert '.frame(minHeight: 48)' in dock
assert 'accessibilityReduceMotion' in dock and 'accessibilityReduceTransparency' in dock
assert 'ScrollViewReader' in dock and 'isAccessibilitySize' in dock
assert '.keyboardShortcut(tab.keyEquivalent, modifiers: .command)' in dock
assert 'guard selectedTab != tab else { return }' in dock
assert 'selectedTab = tab' in dock
assert 'tabs: availableTabs' in s
assert 'AdminTab.allCases.filter { $0.isAuthorized(for: session) }' in s
assert 'commandShowsNestedWorkflow) && router.presentedRoute != .pury' in s
assert 'SovereignDockHeightKey' in dock and 'adminDockClearance' in s
assert 'branchDisplayName' in dock and 'operatorName' in dock
print('PASS AION dock source, stable routing, selection, accessibility, adaptive layout, and clearance contracts')
