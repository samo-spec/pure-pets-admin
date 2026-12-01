from pathlib import Path
a=Path('PurePetsAdmin/App/AdminAppShell.swift').read_text().split('private struct AdminPeopleDeckView: View')[1]
f=Path('PurePetsAdmin/Features/Providers/ProvidersView.swift').read_text()
assert 'sovereignPeopleRoute' in a
for gate, route in [('canUsers','users'),('canStaff','staff'),('canChats','chats')]:
 assert 'if '+gate in a and 'router.present(.'+route+', session: session)' in a
assert 'if canManageCustomers' in a
assert 'AdminFeatureInspectorSheet(feature: feature)' in f
assert 'viewModel.copyFeatureKey(feature.featureKey)' in f
assert 'viewModel.activeFilter' in f and 'viewModel.selectedProviderType' in f
assert 'dynamicTypeSize.isAccessibilitySize ? 1 : 3' in f
print('Admin People and provider features V10 source contracts passed')
