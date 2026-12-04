from pathlib import Path
root=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
orders=(root/'Features/Fulfillment/FulfillmentListView.swift').read_text()
editor=(root/'ServicesSection/PPServiceEditorView.swift').read_text()
host=(root/'ServicesSection/PPAddEditServiceViewController.m').read_text()
dossier=orders.split('struct FulfillmentDossierView: View',1)[1].split('private struct DossierLedgerRow:',1)[0]
override=orders.split('struct FulfillmentOverrideView: View',1)[1].split('private struct FulfillmentOverrideModal:',1)[0]
for name, part, terms in [
 ('dossier',dossier,['.safeAreaInset(edge: .bottom','actionModel.quickAdvance(record: currentRecord, targetStatus: action.targetStatus)','.disabled(!canAct)','startRecordListener()','startListeningEvents()','onOpenParentOrder(currentRecord.parentOrderID)']),
 ('override',override,['.safeAreaInset(edge: .bottom','allowedTargets.contains(targetStatus)','guard isCommitValid','scrollContentBackground(.hidden)','onCommit(currentRecord.status, targetStatus, cleanReason, internalNote.isEmpty ? nil : internalNote, notifyCustomer)','showDestructiveConfirmation = true','Toggle(','TextEditor(text: $reason)','val.count > 256']),
 ('service',editor,['.safeAreaInset(edge: .bottom','viewModel.setPrice(value)','viewModel.save()','viewModel.validationErrors','viewModel.selectedImage = img']),
 ('service host',host,['self.hidesBottomBarWhenPushed = YES','previousTabBarHidden','tabBar.hidden = YES'])
]:
 for term in terms: assert term in part, f'{name}: {term}'
assert '.padding(.bottom, 150)' not in override
assert '.padding(.bottom, 120)' not in dossier
print('PASS execution dossier, override and service editor layout/action source contracts')
