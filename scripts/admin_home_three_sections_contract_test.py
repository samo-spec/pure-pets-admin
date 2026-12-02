from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
s=(root/'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
def between(a,b): return s.split(a,1)[1].split(b,1)[0]
q=between('private struct CommandQuickActionsDeck: View {','// MARK: - Source and Recovery')
v=s.split('private struct CommandVeterinaryDeck: View {',1)[1]
f=between('private struct CommandAccountingSovereignCard: View {','// MARK: - NextGen V9: Unified Pets Hotel')
assert 'LazyVGrid' in q and 'quickActionsRailView' not in q, 'Quick actions must be discoverable without horizontal scrolling'
for route in ['fulfillment','delivery','services','usersList','audit']:
    assert f'tag: "{route}"' in q
assert 'canOpenServices' in q and 'onRoute(item.tag)' in q
assert 'CommandVeterinaryQuickActionCard(' not in v, 'Duplicate clinic/doctor links must be consolidated'
for key in ['onFilterClinics','onFilterDoctors','onQuickAdd','store.startListening()','store.isLoading','store.totalCount','store.activeCount','store.averageCost','store.premiumCount','store.expiringSoonCount']:
    assert key in v,key
assert 'repeatForever' not in q and 'repeatForever' not in v and 'repeatForever' not in f
assert 'AdminHome_FinanceMargin' in f and 'Capital Efficiency' not in f
assert 'viewModel.grossRevenue' in f and 'viewModel.totalExpenses' in f and 'viewModel.netProfit' in f
assert 'viewModel.isLoading' in f and 'onRoute()' in f
for key in re.findall(r'Language.get\("(AdminHome_[^"]+)"',q+v+f):
    for lang in ['ar','en']:
        assert f'"{key}"' in (root/f'PurePetsAdmin/{lang}.lproj/Localizable.strings').read_text(),(key,lang)
print('PASS scoped home section source contracts')
