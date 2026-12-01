from pathlib import Path
s=Path('PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
assert 'SovereignTabletHomePolicy' in s
assert 'UIDevice.current.userInterfaceIdiom == .pad' in s
assert 'tabletReadyContent' in s and 'tabletPair' in s
ipad=s.split('private func tabletReadyContent',1)[1].split('private var situation:',1)[0]
for v in ['CommandEscalationHero','CommandSourceLedger','CommandPOSDeck','CommandQuickActionsDeck','CommandStockDeck','CommandHotelDeck','CommandVeterinaryDeck','CommandAccountingSovereignCard','CommandPriorityRunway']:
    assert ipad.count(v)==1,v
for v in ['store.canAccessHotel','store.canOpenWantedPets','store.canOpenServices','route(signal.id)','route("hotel")','route("vets")','route("accounting")','store.readiness.failedAreas','store.readiness.loadingAreas']:
    assert v in ipad,v
assert 'AnyLayout' in ipad
assert 'tabletHome: true' in ipad
assert 'tabletChrome' in s and 'if tabletHome' in s
assert 'if isTabletHome' in s
print('PASS iPad SOV11 layout, route and data contracts')
