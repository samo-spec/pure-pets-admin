from pathlib import Path
root=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
finance=(root/'Features/More/AccountingView.swift').read_text()
orders=(root/'Features/Fulfillment/FulfillmentListView.swift').read_text()
pickup=(root/'Fulfillment/PPDeliveryPickupStoreSheet.swift').read_text()
# Presentation-only source checks, not runtime certification.
main=finance.split('struct AdminAccountingView: View',1)[1].split('struct AdminAddExpenseSheet:',1)[0]
statement=(root/'Accounting/LedgerStatement.swift').read_text()
service=(root/'Accounting/PPAccountingService.swift').read_text()
for term in ['LedgerAmount(value:', 'scopeControls(scope)', 'model.select(next)', 'LedgerMode.allCases',
             'register(proxy, wide)', 'show(.expenses, proxy, wide, filter: group.id)',
             'model.sheet = .details(entry, scope)', 'data.net == nil', 'ledgerText("Retry")']:
    assert term in main,term
assert 'metricQuadrantGrid' not in main
expense=finance.split('struct AdminAddExpenseSheet:',1)[1].split('struct LedgerReceipt:',1)[0]
for term in ['LedgerCategory.choices', 'LedgerFormat.amount(amount)', 'model.record(amount: parsed, category: category',
             'lastSubmission != draft', 'interactiveDismissDisabled(saving || edited)', 'failure = error.localizedDescription']:
    assert term in expense,term
for term in ['amount.isFinite, amount > 0', 'expectedBranchID: target.branch', 'idempotencyKey: key',
             'income = dashboard.income', 'cost = dashboard.expenses', 'guard let income, let cost else { return nil }']:
    assert term in statement,term
for term in ['createAccountingDocument','voidAccountingDocument','getAccountingWorkspace',
             'expectedBranchID == branch', 'requestID == book.requestID','staff.hasPermission(permission, inBranch: branch)']:
    assert term in service,term
card=orders.split('private struct FulfillmentHeroCard:',1)[1].split('// MARK: - Subviews: Fulfillment Order Dossier',1)[0]
for term in ['record.nextQuickAction','onQuickAdvance(action.targetStatus)','disabled(actionsDisabled)','onOverride','onTapCard','record.items.prefix(4)','UIPasteboard.general.string = record.parentOrderNumber','dynamicTypeSize.isAccessibilitySize']:
    assert term in card,term
filters=orders.split('private struct FulfillmentFilterSheet:',1)[1].split('// MARK: - Active Filter Tag Chip',1)[0]
for term in ['selectedMode = "all"','selectedMode = "platform"','selectedMode = "partner"','Toggle(isOn: $onlyUrgent)','sortOption = option','sortOption = .newest','FilterActiveTagChip','dismiss()']:
    assert term in filters,term
sheet=pickup.split('public struct PPDeliveryPickupStoreSheet:',1)[1]
for term in ['viewModel.selectChoice(store)','viewModel.validateSession()','onConfirm(viewModel.selectedBranchId.flatMap','disabled(!canConfirm)','viewModel.loadMore()','viewModel.loadOptions()','viewModel.isCurrentStoreUnavailable','diagnosticErrorSection','emptyStateSection','accessibilityReduceMotion']:
    assert term in sheet,term
print('PASS AION finance, expense, fulfillment actions, filters and pickup source checks')
