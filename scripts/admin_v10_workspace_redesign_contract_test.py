from pathlib import Path
root=Path('PurePetsAdmin')
a=(root/'CategoriesSection/PPAuditLogViewController.m').read_text()
b=(root/'Banners/PPBannersListVC.m').read_text()
c=(root/'Banners/PPFlagshipBannerCardCell.m').read_text()
l=(root/'Features/More/PPListingsCommandCenterView.swift').read_text()
m=(root/'Features/Community/AdminCommunityControlCenter.swift').read_text()
assert 'UISheetPresentationController *presentation' in a
assert 'tagView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor' in a
assert 'kLang(@"Audit_Live_Fidelity")' not in a
assert 'tv.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight' in a
assert 'self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever' in b
assert '_bannerCanvas.heightAnchor constraintEqualToAnchor:_bannerCanvas.widthAnchor multiplier:0.50' in c
assert '.frame(maxWidth: .infinity, alignment: .leading)' in l[l.index('private func listingCard'):l.index('private func thumbnailPlaceholder')]
assert 'ViewThatFits(in: .horizontal)' in l
assert 'if record.primaryMediaURL != nil && !locationText.isEmpty' in m
assert 'SovereignAdoptionRecord' in m
for action in ['resetAllFilters','applyFilter','handleShareReport','handleCopyFullPayload']: assert action in a
for action in ['onPrimaryAddTapped','onGroupMenuTapped','onAddBannerToGroupTapped']: assert action in b
assert 'viewModel.approveListing(item)' in l and 'viewModel.itemForRejectionSheet = item' in l
assert 'store.openDossier(record)' in m and 'await store.applyFilters()' in m
print('V10 admin workspace source contracts passed')
