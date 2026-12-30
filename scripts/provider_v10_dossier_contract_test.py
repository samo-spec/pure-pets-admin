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

class ProviderFileContract(unittest.TestCase):
 @classmethod
 def setUpClass(cls):
  community=(root/"Features/Community/AdminCommunityControlCenter.swift").read_text()
  cls.store=community.split("private final class StaffAdoptionReviewStore",1)[1].split("struct StaffAdoptionReviewSheet",1)[0]
  cls.window=community.split("private struct ProviderReviewWindow",1)[1].split("struct StaffAdoptionReviewSection",1)[0]
  cls.case=community.split("struct StaffAdoptionReviewSection",1)[1].split("private var issue: some View",1)[0]
  cls.file=s.split("public struct AdminProviderApplicationDetailView",1)[1].split("// MARK: - Saved agreement summary",1)[0]
  cls.access=s.split("private enum PartnerReviewAccess",1)[1].split("// MARK: - Applications View Model",1)[0]

 def includes(self,source,*parts):
  for part in parts:
   self.assertTrue(part in source, "Missing contract: "+part)

 def test_organization_summary_is_independent_of_private_review(self):
  for start,end in (("private func narrowFile","private var wideFile"),("private var wideFile","private var reviewContent")):
   layout=self.file.split(start,1)[1].split(end,1)[0]
   self.assertLess(layout.index("identity"),layout.index("if isOrganization"))
   self.includes(layout,"organizationPlan","organizationReview","reviewHistorySection")
   first=layout.split("if isOrganization",1)[1].split("} else",1)[0]
   self.assertFalse(any(x in first for x in ("reviewContent","applicantAndBusinessSection","identifiersMatrix")))
  case=self.file.split("private var organizationPlan",1)[1].split("private var reviewButton",1)[0]
  self.includes(case,"application.planSnapshot","if canOpenTerms","StaffAdoptionReviewSection(",
                ".organization(application.communityOrganizationId)","onRefreshApplication:")
  self.includes(self.access,'application.providerType != "organization"')

 def test_window_and_reload_ownership(self):
  self.includes(self.window,"window?.windowScene","object: scene",".foregroundActive","UIScene.willDeactivateNotification")
  self.includes(self.case,"providerWindowActive == true",".task(id: reviewActive)","if !active { store.reset() }")
  auth=self.case.split("PPAdminCommandAuthorizationDidChangeNotification",1)[1].split("UserManagerAuthStateDidChangeNotification",1)[0]
  self.assertLess(auth.index("if store.application == nil"),auth.index("await store.load()"))
  self.includes(self.file,"String(accessRevision)",".id(fileRevision","accessRevision &+= 1")

 def test_refresh_always_has_a_case_or_explanation(self):
  self.includes(self.case,'orgText("windowInactive")','orgText("checking")','orgText("denied")',
                'orgText("applicationOnly")','orgText("evidencePermission")',
                'orgText("caseUnavailable")',"if let notice = store.message","!store.item.isEmpty",
                "!store.didStartRead || store.busy","admin.adoption.review.refresh")
  self.includes(self.store,"didStartRead = true",'message = orgText("caseUnavailable")',"token == generation")

 def test_mismatched_case_cannot_drive_a_decision(self):
  self.includes(self.store,'summary["organizationId"] as? String == subject',
                'summary["profileId"] as? String == applicationID','application.applicationID == applicationID',
                'applicationID == application.userId + "_organization"',
                'application.version == (item["applicationVersion"] as? Int)',
                'application.status == text("providerStatus")',
                "guard !item.isEmpty, canRead, matchesApplication else { return [] }",
                "actions.contains(action)","guard !busy, validDecision")
  self.includes(self.case,".onChange(of: loadedApplicationMatches)", "if matches { requestedParentRefresh = false }",
                "else if !requestedParentRefresh","onRefreshApplication?()")

 def test_case_evidence_requires_audited_access(self):
  rights=self.store.split("var canRead: Bool",1)[1].split("func text(",1)[0]
  self.assertNotIn('permits("providers.view")',rights)
  self.includes(self.store,'guard !busy, validAccess, canRead, matchesApplication',
                'permits("community.organization.verify")','ids == examined','if hasReviewed { result.append("verify") }')
  self.includes(self.case,'if store.matchesApplication, store.permits("community.organization.verify")')

 def test_file_and_document_access_tracks_current_staff(self):
  self.includes(self.access,"uid == Auth.auth().currentUser?.uid","staff.uid == uid && staff.isActive() && staff.hasGlobalScope()",
                'staff.hasPermission("providers.view") || staff.hasPermission("providers.manage")')
  self.includes(self.file,"guard canReadFile, let match","if !canReadFile { selectedInspectionDoc = nil }",
                "if !PartnerReviewAccess.permits(fileActor) { reviewingApplication = nil }",
                "if !canOpenTerms { showingAdvancedSubscriptionDossier = false }",
                "if !canOpenLedger { showingFinance = false }","UserManagerAuthStateDidChangeNotification")
  inspection=s.split("private struct PPDocumentInspectionSheet",1)[1].split("func submitDecision",1)[0]
  self.includes(inspection,"guard PartnerReviewAccess.canReadFile(reviewerUID)",
                "current.version == documentItem.applicationVersion",'record["documentId"] as? String == documentItem.documentID',
                'record["fileUrl"] as? String == documentItem.fileUrl')

 def test_expiry_and_reviewer_drafts(self):
  self.includes(self.access,".withFractionalSeconds","let wholeSeconds = ISO8601DateFormatter()",
                "formatter.date(from: expiry) ?? wholeSeconds.date(from: expiry) else { return false }","return end > now")
  review=s.split("private struct ProviderReviewDecisionSheet",1)[1].split("private struct PPDocumentInspectionSheet",1)[0]
  self.includes(review,"notesByDecision","paragraphs.lastIndex(of: block)","paragraphs.remove(at: index)",
                "PartnerReviewAccess.evidenceReady(current)","MarketplaceSubscriptionHandoff(")

 def test_file_and_case_copy_available_in_both_languages(self):
  import re
  for language in ("en","ar"):
   strings=(root/(language+".lproj")/"Localizable.strings").read_text()
   for key in ("OrgReview_applicationOnly","OrgReview_evidencePermission",
               "OrgReview_windowInactive","OrgReview_caseUnavailable","ProviderFile_VerifyDocument",
               "ProviderFile_DocUnavailable","ProviderFile_ReasonRequired","ProviderFile_References",
               "ProviderFile_Jump","ProviderFile_NoContact","ProviderFile_Compose","ProviderFile_HideBank",
               "ProviderFile_ShowBank","ProviderFile_MissingRecords","ProviderFile_Expiry","ProviderFile_CheckingTerm",
               "ProviderFile_Declined","ProviderFile_Resubmission"):
    self.assertEqual(len(re.findall(r'^"'+key+r'"\s*=\s*"[^"]+";',strings,re.MULTILINE)),1,(language,key))

if __name__=="__main__": unittest.main()
