from pathlib import Path
root=Path(__file__).resolve().parents[1]/'PurePetsAdmin/Features/POS'
s=(root/'POSFastSellView.swift').read_text()
customer=(root/'POSCustomerPickerSheet.swift').read_text()
credit=(root/'POSCreditCheckout.swift').read_text()
main=s.split('struct AdminPOSFastSellView: View',1)[1].split('private struct POSApexFlightDeck:',1)[0]
dock=s.split('private struct POSApexFlightDeck:',1)[1].split('private struct POSSlideToSaleButton:',1)[0]
assert 'AnyLayout(HStackLayout' in main
assert 'checkoutReservedHeight' not in main
assert 'cartAnchor = frame' in main
for key in ['viewModel.requestSalesChannelChange(channel)','viewModel.selectedCustomer = customer','viewModel.updateQuantity(item, newQuantity: target)','viewModel.applyDiscount(discount)','viewModel.setDeliveryFee(fee)','viewModel.acknowledgeCompletedReceipt()','completeVariantPickerHandoff','canCreateCustomer: session.hasPermission("pos.sell")','viewModel.addReservedUnitToCart(']:
 assert key in main,key
for key in ['viewModel.submitOrder(cashReceived: isCash ? tenderedAmount : nil)','!viewModel.hasExpiredItems','!hasShortfall','viewModel.canIssueCredit','viewModel.clearDiscount()','viewModel.clearDeliveryFee()','viewModel.attachedCheque = cheque']:
 assert key in dock,key
for name,end,action,commit in [('struct POSDiscountSheet:', 'struct POSDeliveryFeeSheet:', 'actionButtonsSection','onApply(draftDiscount)'),('struct POSDeliveryFeeSheet:', 'struct POSCategoryLensSheet:', 'actionSection','onApply(parsedFee)')]:
 part=s.split(name,1)[1].split(end,1)[0]
 assert '.safeAreaInset(edge: .bottom' in part and action in part and commit in part
assert 'pos.customer.search' in customer and 'onSelect: { select(customer) }' in customer
assert 'model.submitCreditOrder(settlement: settlement)' in credit and '.safeAreaInset(edge: .bottom' in credit
print('PASS POS counter layout and checkout source contracts')
