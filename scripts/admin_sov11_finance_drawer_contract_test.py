from pathlib import Path
r=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
f=(r/'Features/More/AccountingView.swift').read_text()
d=(r/'Features/CommandCenter/AdminCommandCenterScreen.swift').read_text().split('private struct AdminNextGenSidePanelNav: View',1)[1].split('private var footnoteView:',1)[0]
ledger=(r/'Accounting/LedgerStatement.swift').read_text()
assert 'operand("Revenue"' in f and 'operand("Expenses"' in f and '0.96), 0.04' not in f
assert 'data.hasFallback || data.incomplete' in f and 'amount.isFinite' in ledger
assert 'LedgerLine(title: LedgerCategory.label(category)' in f and 'interactiveDismissDisabled(saving || edited)' in f
assert 'dynamicTypeSize' in f and 'AnyLayout(VStackLayout' in f
for x in ['model.record(amount: parsed, category: category', 'model.sheet = .report(LedgerReport(',
          'model.sheet = .details(entry, scope)', 'model.select(next)', 'mode = item',
          '.confirmationDialog(ledgerText("ConfirmVoid")', 'model.void(entry, reason: cleanReason',
          'error = failure.localizedDescription', 'ShareLink(item: report.text)', 'UIPasteboard.general.string = report.text']:
    assert x in f,x
for x in ['onRoute(tag)','onSelectBranch()','onAccount()','onLogout()','onLanguage()','onRefresh()','readinessText','canSwitchBranch']:
    assert x in d,x
assert 'repeatForever' not in d and 'commandRouteConsole' in d and 'safeAreaInsets.top' in d
print('PASS SOV11 financial presentation and drawer source contracts')
