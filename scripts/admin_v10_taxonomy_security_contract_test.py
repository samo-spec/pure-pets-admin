from pathlib import Path
r=Path('PurePetsAdmin')
c=(r/'Features/More/CategoriesView.swift').read_text()
a=(r/'Features/More/AccountView.swift').read_text().split('struct AdminSecurityVaultSheetView: View')[1].split('struct AdminSupportConciergeSheetView: View')[0]
s=(r/'ThirdParty/PPCells/PPSettingsViewController.m').read_text()
assert 'sovereignSpeciesPreview' in c
assert 'Color.clear\n                            }' not in c[c.index('struct AdminCategoryCardView'):c.index('struct AdminCategoryTreeBranch')]
assert 'sovereignTaxonomyActions' in c
assert 'ViewThatFits(in: .horizontal)' in c
assert 'SHA256:' not in a and '100% Secured' not in a and 'AES-256' not in a
assert 'deviceModelDisplayName' in a and 'viewModel.toggleBiometrics(to: newValue)' in a
assert 'FIRFirestoreSourceServer' in s
assert '0.45 * NSEC_PER_SEC' not in s
assert 'Settings_Telemetry_Status_Healthy' not in s
assert 'CFBundleShortVersionString' in s
for v in ['pp_purgeCache','pp_openSecurityVault','pp_handleLogout','pp_selectThemeWithStyle']: assert v in s
assert 'viewModel.saveCategory(newCat, isNew: true)' in c
print('Taxonomy and security workspace source contracts passed')
