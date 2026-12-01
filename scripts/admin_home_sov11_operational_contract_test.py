from pathlib import Path
s=Path('PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
def scope(a,b): return s.split(a,1)[1].split(b,1)[0]
h=scope('private struct CommandCenterChrome: View','private struct StaffTagShape')
e=scope('private struct CommandEscalationHero: View','private struct CommandLoadSpine: View')
p=scope('private struct CommandPOSDeck: View','private struct CommandPOSHomeFigures: View')
hotel=scope('private struct CommandHotelUnifiedCard: View','private struct CommandHotelDeck: View')
assert 'sovereignBranchIdentity' in h
assert 'onSelectBranch()' in h and 'onReviewSources' in h and 'onAccount' in h and 'onOpenSidePanel()' in h
assert 'repeatForever' not in e and 'onPrimary(primary)' in e
assert 'signal.count > 0' in s[s.index('private var loadSegments'):s.index('private var tierGroups')]
assert 'LazyVGrid' in p
for route in ['pos','posHistory','proformaInvoices','wantedPets']: assert f'onRoute("{route}")' in p
assert 'showsQuickExpenseSheet = true' in p and 'telemetryStore.manualRefresh()' in p and 'telemetryStore.lastFetchDate' in p
assert 'hotelMetricsAvailable' in hotel and 'viewModel.totalRoomsCount > 0' in hotel
assert 'repeatForever' not in hotel and 'LiveSync' not in hotel
for action in ['Button(action: onRoute)','action: onOpenReception','action: onOpenArrivals','action: onOpenDepartures']: assert action in hotel
assert 'viewModel.maintenanceRoomsCount' in hotel
print('PASS Sovereign V11 scoped home presentation and route contracts')
