from pathlib import Path
s=(Path(__file__).resolve().parents[1]/'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
h=s.split('private struct CommandCenterChrome: View',1)[1].split('private struct StaffTagShape',1)[0]
e=s.split('private struct CommandEscalationHero: View',1)[1].split('private struct CommandLoadSpine: View',1)[0]
p=s.split('private struct CommandPOSDeck: View',1)[1].split('private struct CommandPOSHomeFigures: View',1)[0]
assert 'compactCommandRail' in h and 'sourceControl' in h and 'accountControl' in h
assert 'severityMatrix' in e and 'onPrimary(primary)' in e and 'model.primaryCountText' in e
assert 'registerLedger' in p and 'shiftSummary' in p and 'registerActions' in p
for route in ['pos','posHistory','proformaInvoices','wantedPets']:
    assert f'onRoute("{route}")' in p
for contract in ['telemetryStore.canSell','telemetryStore.canView','canOpenWantedPets','showsQuickExpenseSheet = true','telemetryStore.manualRefresh()','telemetryStore.retry()','telemetryStore.lastFetchDate','telemetryStore.formattedTodaySales','telemetryStore.todayReceiptsCount','telemetryStore.updateBranch','telemetryStore.markNeedsReloadOnAppearance()','home.pos.salesDisclosure','home.pos.startSale']:
    assert contract in p,contract
assert 'dynamicTypeSize.isAccessibilitySize' in p and 'repeatForever' not in h+e+p
print('PASS command rail, escalation and register source contracts')
