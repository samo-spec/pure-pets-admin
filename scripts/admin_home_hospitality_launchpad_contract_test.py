from pathlib import Path
s = (Path(__file__).resolve().parents[1] / 'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
q = s.split('private struct CommandQuickActionsDeck: View', 1)[1].split('// MARK: - Source and Recovery', 1)[0]
h = s.split('private struct CommandHotelUnifiedCard: View', 1)[1].split('private struct CommandHotelDeck: View', 1)[0]
assert 'launchPriority' in q and 'managementItems' in q and 'compact: true' in q
for tag in ('fulfillment','delivery','services','usersList','audit'):
    assert f'tag: "{tag}"' in q
assert 'canOpenServices' in q and 'onRoute(item.tag)' in q
assert 'occupancySignal' in h and 'statusTile' in h and 'arrivalDeparture' in h
for metric in ('occupiedRoomsCount','availableRoomsCount','cleaningRoomsCount','maintenanceRoomsCount','inHouseGuestsCount','totalRoomsCount','attentionGuestsCount','arrivalsTodayCount','departuresTodayCount'):
    assert 'viewModel.' + metric in h
for contract in ('viewModel.canViewHotel','viewModel.requiresBranchSelection','viewModel.isLoading','viewModel.errorMessage == nil','viewModel.commandCenterSnapshot != nil','hotelMetricsAvailable ? count.formatted() : "—"','Button(action: onRoute)','action: onOpenReception','action: onOpenArrivals','action: onOpenDepartures'):
    assert contract in h, contract
assert 'typeSize.isAccessibilitySize' in h and 'dynamicTypeSize.isAccessibilitySize' in q
assert 'repeatForever' not in h+q
print('PASS hospitality and operations launchpad source contracts')
