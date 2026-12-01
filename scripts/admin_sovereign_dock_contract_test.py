from pathlib import Path
s=Path('PurePetsAdmin/App/AdminAppShell.swift').read_text()
dock=s[s.index('struct V6GlobalTabBar: View'):s.index('// MARK: - Shared shell interaction style')]
assert 'SovereignCommandRail' in dock
assert 'RoundedRectangle(cornerRadius: 15' in dock
assert 'accessibilityReduceMotion' in dock and 'accessibilityReduceTransparency' in dock
assert '.isAccessibilitySize' in dock and 'ScrollViewReader' in dock
assert '.keyboardShortcut(tab.keyEquivalent, modifiers: .command)' in dock
assert '.accessibilityAddTraits(isSelected ? .isSelected : [])' in dock
assert 'ForEach(tabs)' in dock
assert 'tabs: availableTabs' in s
assert 'AdminTab.allCases.filter { $0.isAuthorized(for: session) }' in s
assert 'commandShowsNestedWorkflow) && router.presentedRoute != .pury' in s
assert 'SovereignDockHeightKey' in s and 'adminDockClearance' in s
assert 'branchDisplayName' in dock and 'operatorName' in dock
print('Sovereign Admin dock source contract passed')
