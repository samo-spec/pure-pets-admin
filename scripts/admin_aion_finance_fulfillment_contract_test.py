from pathlib import Path
root=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
finance=(root/'Features/More/AccountingView.swift').read_text()
orders=(root/'Features/Fulfillment/FulfillmentListView.swift').read_text()
pickup=(root/'Fulfillment/PPDeliveryPickupStoreSheet.swift').read_text()
# Presentation-only source checks, not runtime certification.
main=finance.split('struct AdminAccountingView: View',1)[1].split('struct AdminAddExpenseSheet:',1)[0]
for term in ['heroBalancePrism','periodSelectorMatrix','categoryWaterfallCard','modeSegmentedControl','ledgerContentView','financeEvidenceAvailable ? value : "—"','viewModel.inspectingTransaction = txn']:
    assert term in main,term
assert 'metricQuadrantGrid' not in main
expense=finance.split('struct AdminAddExpenseSheet:',1)[1].split('struct AdminExpenseDetailSheet:',1)[0]
for term in ['AccountingCategoryConfig.allCategories','amt.isFinite, amt > 0','viewModel.addExpense(amount: amt, category: selectedCategory, description: descriptionText)','interactiveDismissDisabled(isSubmitting)']:
    assert term in expense,term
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
