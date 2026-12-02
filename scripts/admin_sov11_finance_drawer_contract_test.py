from pathlib import Path
r=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
f=(r/'Features/More/AccountingView.swift').read_text()
d=(r/'Features/CommandCenter/AdminCommandCenterScreen.swift').read_text().split('private struct AdminNextGenSidePanelNav: View',1)[1].split('private var footnoteView:',1)[0]
assert 'cashFlowInstrument' in f and '0.96), 0.04' not in f
assert 'financeEvidenceAvailable' in f and 'amt.isFinite' in f
assert 'expenseReviewDock' in f and 'interactiveDismissDisabled(isSubmitting)' in f
assert 'dynamicTypeSize.isAccessibilitySize' in f
for x in ['viewModel.addExpense(amount: amt, category: selectedCategory, description: descriptionText)', 'viewModel.showsExportSheet = true','viewModel.inspectingTransaction = txn','viewModel.selectedPeriod = period','viewModel.selectedLedgerMode = mode']:
    assert x in f,x
for x in ['onRoute(tag)','onSelectBranch()','onAccount()','onLogout()','onLanguage()','onRefresh()','readinessText','canSwitchBranch']:
    assert x in d,x
assert 'repeatForever' not in d and 'commandRouteConsole' in d and 'safeAreaInsets.top' in d
print('PASS SOV11 financial presentation and drawer source contracts')
