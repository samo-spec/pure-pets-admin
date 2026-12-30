"""Local source-contract tests for the provider ledger selection and metric experience."""
from pathlib import Path
import unittest

SRC=(Path(__file__).resolve().parents[1]/'PurePetsAdmin/Features/Providers/AdminProviderAccountingView.swift').read_text()

class ProviderAccountingApexUX(unittest.TestCase):
    def test_picker_searches_provider_id_name_and_profile(self):
        self.assertIn('private var providerPickerSheet:',SRC)
        self.assertIn('query["search"] = term',SRC)
        self.assertIn('directoryQuery == term',SRC)
        self.assertIn('query["cursor"] = directoryCursor',SRC)
        self.assertIn('"sortBy": "pending_desc"',SRC)
        self.assertIn('provider.phone',SRC)
        self.assertIn('provider.providerType',SRC)
        self.assertIn('filteredProviderDirectory',SRC)

    def test_partner_directory_distinguishes_unavailable_access_and_empty(self):
        picker = SRC.split("private var providerPickerSheet:", 1)[1].split("private func providerDirectoryRow", 1)[0]
        fetch = SRC.split("public func fetchApprovedProviders", 1)[1].split("public func correlateCurrentIdentity", 1)[0]
        for token in ['FunctionsErrorCode.notFound', 'FunctionsErrorCode.permissionDenied',
                      'fin("DirectoryUnavailable")', 'fin("DirectoryFailure")', 'resetForAccessLoss()',
                      'result?["contractVersion"] as? Int == 1', 'balance.doubleValue.isFinite',
                      'page.count == rows.count', 'term == providerSearchTerm']:
            self.assertIn(token, fetch + picker)
        self.assertIn('fin("DirectoryEmpty")', picker)
        self.assertIn('fin("DirectoryAccounts")', picker)
        self.assertNotIn('wifi.exclamationmark', picker)
        self.assertNotIn('filteredProviderDirectory.count', picker)
        self.assertNotIn('Providers_Verified_QuickSelect', picker)
        self.assertNotIn('doubleValue ?? 0', fetch)

    def test_picker_preserves_loaded_accounts_and_retries_the_right_page(self):
        picker = SRC.split("private var providerPickerSheet:", 1)[1].split("private func providerDirectoryRow", 1)[0]
        self.assertIn('.task(id: providerSearchTerm)', picker)
        self.assertIn('guard viewModel.directoryQuery == providerSearchTerm else { return [] }', SRC)
        self.assertIn('generation == self.directoryGeneration', SRC)
        self.assertIn('more: viewModel.directoryCursor != nil', picker)
        self.assertLess(picker.index('ForEach(filteredProviderDirectory'), picker.index('directoryFooter'))
        changed = SRC.split('case FunctionsErrorCode.aborted.rawValue:', 1)[1].split('default:', 1)[0]
        self.assertIn('directoryCursor = nil', changed)
        self.assertIn('verifiedProviders = []', changed)

    def test_ledger_responses_cross_the_actor_boundary_as_values(self):
        self.assertIn('PPProviderService.shared().accounting(operation, parameters: parameters)',SRC)
        self.assertIn('deliverPartnerReply(reply, error, completion: completion)',SRC)
        self.assertIn('let encoded: Result<Data, Error>',SRC)
        self.assertIn('JSONSerialization.isValidJSONObject(reply)',SRC)
        self.assertIn('requestPartnerLedger("createProviderSettlementBatch"',SRC)

    def test_profile_report_rejects_unscoped_response(self):
        report = SRC.split('requestPartnerLedger("getProviderCommissionReport"', 1)[1].split('self.sourceRows = rows.map', 1)[0]
        self.assertIn('if let profile = self.accountProfile', report)
        self.assertIn('result?["profileId"] as? String == profile', report)
        self.assertIn('rows.allSatisfy(matches)', report)
        self.assertIn('payouts?.allSatisfy(matches) == true', report)
        self.assertIn('accountProfile = account.profile', SRC)
        self.assertNotIn('selectedProfile.isEmpty || $0.profile', SRC)
        self.assertIn('fin("ProfileReportUnavailable")', report)

    def test_access_loss_clears_sensitive_state_and_retry_has_a_target(self):
        reset = SRC.split('private func resetForAccessLoss()', 1)[1].split('public func correlateCurrentIdentity', 1)[0]
        for token in ['inputProviderID = ""', 'accountProfile = nil', 'currencyOptions = []',
                      'verifiedProviders = []', 'directoryCursor = nil', 'isRefreshing = false']:
            self.assertIn(token, reset)
        card = SRC.split('private func errorStateCard(message:', 1)[1].split('private var shimmerLoadingSkeleton', 1)[0]
        self.assertIn('if viewModel.currentProviderID.isEmpty', card)
        self.assertIn('Button(action: showProviderPicker)', card)

    def test_directory_copy_and_search_are_localized(self):
        root = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
        for locale in ["ar", "en"]:
            copy = (root / (locale + ".lproj") / "Localizable.strings").read_text()
            for key in ["DirectoryAccounts", "DirectoryUnavailable", "DirectoryChanged", "DirectorySearch",
                        "DirectoryFailure", "DirectoryEmpty", "ProfileReportUnavailable"]:
                self.assertEqual(copy.count('"Fin_' + key + '" = '), 1)
        search = SRC.split('TextField("", text: $providerSearchText)', 1)[1].split('.submitLabel(.search)', 1)[0]
        self.assertIn('.background(alignment: .leading)', search)
        self.assertIn('.multilineTextAlignment(.leading)', search)
        self.assertIn('.accessibilityHidden(true)', search)

    def test_selected_provider_has_verified_identity_and_image_fallback(self):
        self.assertIn('let photoURL: String?',SRC)
        self.assertIn('private func providerAvatar(',SRC)
        self.assertIn('if identity.status.lowercased() == "approved"',SRC)
        self.assertIn('currentIdentity',SRC)
        self.assertIn('AsyncImage(url:',SRC)

    def test_unknown_id_does_not_masquerade_as_approved(self):
        self.assertIn('status: "unknown"',SRC)
        self.assertNotIn('status: "active"\n',SRC)

    def test_financial_split_does_not_invent_value_for_empty_report(self):
        self.assertIn('totalSales > 0 ? min(max(providerNet / totalSales, 0.0), 1.0) : 0',SRC)
        self.assertIn('if summary.totalSales > 0 {',SRC)

    def test_ledger_fetch_preserves_provider_identity_when_requests_overlap(self):
        self.assertIn('private var ledgerRequestGeneration = 0',SRC)
        self.assertIn('guard requestGeneration == self.ledgerRequestGeneration else { return }',SRC)
        self.assertIn('"providerID": cleanID',SRC)
        self.assertIn('requestPartnerLedger("getProviderCommissionReport"',SRC)
        self.assertIn('requestPartnerLedger("getAdminProviderBalancesDirectory"',SRC)
        self.assertNotIn('fetchApplications',SRC)

    def test_ledger_uses_scoped_server_filters(self):
        for token in ['query["fromDate"]', 'query["toDate"]', 'query["status"]', 'query["profileId"]',
                      'sourceRows.filter { $0.currency == iso }', 'dict["currency"] as? String == currency']:
            self.assertIn(token,SRC)

    def test_payout_confirmation_and_uncertain_retry_are_guarded(self):
        for token in ['!chosen.isEmpty', 'chosen.count <= 200', 'model.canPay',
                      'if let frozen { request = frozen }', 'expectedNetPayoutAmount',
                      'ledgerEntryIds', 'UUID().uuidString', 'file.read(upToCount: maximum + 1)',
                      'createProviderSettlementBatch', 'model.currentProviderID == provider']:
            self.assertIn(token,SRC)
        self.assertNotIn('UserDefaults.',SRC)
        self.assertNotIn('write(to:',SRC)

    def test_provider_ledger_read_scope_matches_staff_callable(self):
        root = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
        service = (root / "Providers/PPProviderService.m").read_text()
        read = service.split("static BOOL PPProviderLedgerStaffCanRead", 1)[1].split("static NSError", 1)[0]
        for token in ["current == staff", "staff.uid isEqualToString:authUID", "staff.isActive",
                      "staff.hasGlobalScope", "hasPermission:kStaffPermPaymentsView"]:
            self.assertIn(token, read)
        self.assertNotIn("kStaffPermPaymentsManage", read)
        self.assertIn("!writes || [staff hasPermission:kStaffPermPaymentsManage]", service)
        for source in [SRC, (root / "Features/Providers/ProvidersView.swift").read_text(),
                       (root / "Providers/PPProviderSubscriptionsViewController.m").read_text()]:
            self.assertIn("PPProviderService.canViewAccounting", source)

    def test_missing_plan_rate_does_not_confer_zero_or_legacy_commission(self):
        path = Path(__file__).resolve().parents[1] / "PurePetsAdmin/Providers/PPProviderService.m"
        plan = path.read_text().split("@implementation PPProviderPlan", 1)[1].split("@end", 1)[0]
        self.assertIn('PPProviderPlanNumber(dict[@"platformCommissionRate"])', plan)
        self.assertNotIn('dict[@"commissionRate"]', plan)
        self.assertIn('if (_commissionRate > 100) _commissionRate = NAN;', plan)
        self.assertIn('number >= 0 ? number : NAN', path.read_text())

    def test_rejected_payout_can_be_corrected_without_rekeying_an_uncertain_transfer(self):
        submit = SRC.split("private func commit()", 1)[1].split("@objc(PPFinanceNavigation)", 1)[0]
        invalid = submit.split("case FunctionsErrorCode.invalidArgument.rawValue:", 1)[1].split("case FunctionsErrorCode.failedPrecondition", 1)[0]
        self.assertIn("frozen = nil", invalid)
        self.assertIn('fin("InvalidTransfer")', invalid)
        uncertain = submit.split("guard failure == nil", 1)[1].split("return", 1)[0]
        self.assertIn('fin("Uncertain")', uncertain)
        self.assertNotIn("frozen = nil", uncertain)
        self.assertIn('model.triggerToast(fin("Recheck"), warning: true)', submit)
        self.assertIn('(1...180).contains(reference.utf16.count)', SRC)
        self.assertIn('(3...700).contains(notes.utf16.count)', SRC)

    def test_transfer_only_period_keeps_pdf_available_without_an_empty_csv(self):
        for token in ['.disabled(viewModel.filteredRecords.isEmpty)',
                      'guard !rows.isEmpty || (pdf && !payouts.isEmpty)',
                      'let payouts = viewModel.visiblePayouts',
                      'settlements.filter { $0.currency == currency }',
                      'row["providerID"] as? String == provider',
                      'row["profileId"] as? String == profile',
                      'payoutDetails(payout)', 'payout.reference', 'payout.hasReceipt']:
            self.assertIn(token, SRC)

    def test_ledger_export_is_authorized_in_memory_and_csv_safe(self):
        for token in ['guard viewModel.authorized', 'UIActivityViewController', 'UIGraphicsPDFRenderer',
                      'registerDataRepresentation', '"=+-@".contains(first)']:
            self.assertIn(token,SRC)

    def test_existing_audit_and_filters_remain(self):
        for name in ['ledgerStreamSection(isRegular:', 'copyExecutiveSummary()', 'LedgerStatusFilter', 'LedgerSortOption', 'auditedLedgerCard(record:']:
            self.assertIn(name,SRC)

if __name__=='__main__': unittest.main()
