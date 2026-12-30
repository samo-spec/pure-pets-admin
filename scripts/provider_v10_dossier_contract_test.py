import unittest
from pathlib import Path
root=Path(__file__).resolve().parents[1]/"PurePetsAdmin"
s=(root/"Features/Providers/ProvidersView.swift").read_text()
b=(root/"BranchSection/PPBranchSelectionGateView.swift").read_text()
class Contract(unittest.TestCase):
 def test_no_invented_subscription_actions(self):
  self.assertIn('subscriptionWorkspace?["canManage"]',s)
  self.assertNotIn('case "active": return ["change_plan", "pause", "renew", "cancel"]',s)
 def test_empty_commercial_data(self):
  self.assertIn('commercialValues.contains',s)
 def test_unknown_percentage(self):
  self.assertNotIn('totalCount)) * 100) : 100',s)
 def test_safe_snapshot(self):
  self.assertNotIn('application.planSnapshot as! [String : Any]',s)
 def test_branch_authority(self):
  self.assertIn('contextStore.selectBranch(branch)',b)
  self.assertIn('contextStore.availableBranches.contains',b)
 def test_one_subscription_writer_with_audited_bidi_confirmation(self):
  dossier = (root/"Providers/PPProviderSubscriptionsViewController.m").read_text()
  self.assertNotIn("ProviderSubscriptionActionSheet", s)
  self.assertNotIn("executeSubscriptionCommand(", s)
  self.assertIn("PPSSubscriptionDetailWrapper(profileId: resolvedProfileId",s)
  self.assertEqual(dossier.count("executeSubscriptionCommand:self.pendingCommand"),1)
  for token in ("Language.semanticAttributeForCurrentLanguage", "PPSSubIsolate(price)",
                "PPProviderLocalizedBillingInterval(interval)", "PPSubscriptionIdentity(",
                "updateCount:length limit:500", "expectedPlanHash", "requestTermsChanged",
                'self.partner[@"allowedActions"]', 'self.pendingCommand = payload.copy',
                'self.partner[@"version"]', 'PPSSubReadAccessDenied(error)'):
   self.assertIn(token,dossier)
  self.assertIn('Language.isRTL() ? "ar_QA" : "en_QA"',s)
  self.assertIn('providerLocalizedBillingInterval(interval)',s)
  self.assertIn('partner["userId"] as? String == application.userId',s)
  self.assertIn('ticket == subscriptionRequestID',s)
 def test_signed_refunds_and_confirmed_settlement_binding(self):
  accounting = (root/"Features/Providers/AdminProviderAccountingView.swift").read_text()
  for token in ("PartnerLedgerContract.eligible(", "gross == commission + net",
                "gross < 0 && commission <= 0 && net <= 0", "refunds.isSubset(of: chosen)",
                "model.selectedProfile == profile", "chosen.count <= 200",
                "confirmed.reference == fields.reference", "confirmed.method == method",
                "PartnerLedgerContract.amount(confirmed.net) == amount", "Set(ids) == chosen"):
   self.assertIn(token,accounting)
 def test_access_controls_are_explicit_and_localized(self):
  accounting = (root/"Features/Providers/AdminProviderAccountingView.swift").read_text()
  for token in ("case branches, products, publishing, services", "1...10_000", "PartnerPlanControl.quota(limit)",
                "rows.append(rule.draft())", "reservedKey", '"limitValue": proposedLimit', "AccessDefaults"):
   self.assertIn(token,accounting)
  for language in ("en","ar"):
   strings=(root/(language+".lproj")/"Localizable.strings").read_text()
   for key in ("branches","products","publishing","services"):
    for prefix in ("Fin_Access_","Fin_AccessHint_"):
     self.assertEqual(strings.count('"'+prefix+key+'"'),1)
 def test_exact_paid_term_and_acknowledged_invoice(self):
  dossier = (root/"Providers/PPProviderSubscriptionsViewController.m").read_text()
  finance = (root/"Features/Providers/AdminProviderAccountingView.swift").read_text()
  for token in ('["create", "change_plan", "renew"]', 'plan["priceAmount"]',
                'plan["costType"] as? String == "percentage"', 'fin("AccessOff")', 'fin("AccessUncapped")'):
   self.assertIn(token,finance)
  for token in ('[PPFinanceNavigation accessLines:plan]', 'request[@"commissionChanged"]',
                'PPFinanceNavigation amountDue:action plan:terms', 'isEqualToNumber:self.amountDue',
                'self.pendingCommand[@"collectedAmount"] && !PPSSubString(result[@"invoiceId"]).length',
                'self.amountDue.doubleValue <= 0', 'self.paymentCurrency', 'Fin_PaymentPermission'):
   self.assertIn(token,dossier)
  self.assertNotIn('self.collectedAmount.text =', dossier)
  self.assertNotIn('self.paymentReference.text =', dossier)
 def test_review_bound_to_current_snapshot_and_actor(self):
  self.assertEqual(s.count("viewModel.submitReview("),1)
  self.assertIn('["pending", "submitted", "under_review", "resubmitted"]',s)
  for token in ("PartnerReviewAccess.permits(reviewerUID)", "current.version == application.version",
                "application.userId != Auth.auth().currentUser?.uid", "staff.isActive() && staff.hasGlobalScope()",
                "current.version == expectedVersion.intValue",
                "current.status == application.status", "current.userId == application.userId",
                "idempotencyKey: requestID", "if lastReview != fingerprint", "ticket == self.listenerID",
                'result?["applicationId"] as? String == appID', 'result?["decision"] as? String == decision'):
   self.assertIn(token,s)
 def test_commission_editor_is_scoped_and_confirms_exact_result(self):
  service=(root/"Providers/PPProviderService.m").read_text()
  dossier=(root/"Providers/PPProviderSubscriptionsViewController.m").read_text()
  finance=(root/"Features/Providers/AdminProviderAccountingView.swift").read_text()
  rights=service.split("+ (BOOL)canManagePartnerPayments",1)[1].split("- (void)saveCommissionRules",1)[0]
  for token in ("staff.uid isEqualToString:uid", "staff.hasGlobalScope", "staff.isActive",
                "kStaffPermProvidersManage","kStaffPermPaymentsManage"):
   self.assertIn(token,rights)
  self.assertIn('result[@"canManageCommission"]',dossier)
  self.assertIn('[PPFinanceNavigation commission:self.partner actor:self.actorUID',dossier)
  self.assertEqual(service.count('HTTPSCallableWithName:@"saveProviderCommissionRules"'),1)
  for token in ('"expectedVersion": version','"defaultBps": NSNull()', "let id = frozenID ??",
                "saved.version == version + 1", "saved.products == products", "saved.services == services",
                "draft.confirms(confirmed)", "FunctionsErrorCode.aborted", "conflict = true",
                "PPProviderService.canManagePartnerPayments", "Auth.auth().currentUser?.uid == actor",
                'Language.isRTL() ? "ar_QA" : "en_QA"', "accessibilityFocused($announce)"):
   self.assertIn(token,finance)
 def test_localized_partner_decisions_and_commission(self):
  import re
  keys = []
  for locale in ("ar","en"):
   catalog=(root/(locale+".lproj")/"Localizable.strings").read_text()
   added=re.findall(r'^"(Fin_(?:Rules|Review)[A-Za-z]+)" = "[^"]+";',catalog,re.MULTILINE)
   self.assertEqual(len(added),len(set(added)))
   keys.append(set(added))
  self.assertEqual(*keys)
  self.assertTrue({"Fin_RulesUncertain","Fin_RulesRate","Fin_ReviewStale","Fin_RulesConflict"} <= keys[0])
 def test_retired_routes_are_not_compiled_or_linked(self):
  project=(root.parent/"PurePetsAdmin.xcodeproj/project.pbxproj").read_text()
  for file in ("AdminDashboardViewController.m", "Shared/Routing/PPAdminRouteFactory.m"):
   source=(root/file).read_text()
   for route in ("PPProviderApplicationsHostingController","PPProviderFeaturesHostingController","AdminProviderAccountingHostingController"):
    self.assertIn(route,source)
  for name in ("PPProviderApplicationsViewController","PPProviderAccountingViewController","PPProviderFeatureAccessViewController"):
   self.assertNotIn(name,project)
   self.assertFalse((root/"Providers"/(name+".m")).exists())
if __name__=="__main__": unittest.main()
