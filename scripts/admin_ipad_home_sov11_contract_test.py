from pathlib import Path
s=Path('PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
assert 'CommandTabletLayout' in s
assert 'UIDevice.current.userInterfaceIdiom == .pad' in s
assert 'if isTabletHome' in s and 'if tabletHome' in s
ipad = s.split('private func tabletReadyContent(', 1)[1].split('private func register(', 1)[0]
shared = s.split('private func register(', 1)[1].split('private var roleDisplayName:', 1)[0]
for name in ('priorityBoard', 'register', 'CommandTabletQuickActionGrid', 'inventory', 'boarding', 'veterinary', 'accounting'):
    assert ipad.count(name + '(') == 1, name
for gate in ('store.canAccessHotel', 'store.canOpenServices'):
    assert gate in ipad, gate
for route in ('store.canOpenWantedPets', 'route("hotel")', 'route("vets")', 'route("accounting")'):
    assert route in shared, route
assert 'route(signal.id)' in s
assert 'AnyLayout' in s.split('private struct CommandTabletLayout', 1)[1].split('struct AdminCommandCenterScreenView', 1)[0]
assert 'CommandSourceLedger' not in ipad and 'CommandPriorityRunway' not in ipad
assert 'store.readiness.failedAreas' in s and 'store.readiness.loadingAreas' in s
assert 'ViewThatFits(in: .horizontal)' in s and 'compactHeader' in s
print('PASS iPad layout, route and data contracts')
