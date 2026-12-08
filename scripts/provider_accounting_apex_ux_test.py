"""Local source-contract tests for the provider ledger selection and metric experience."""
from pathlib import Path
import unittest

SRC=(Path(__file__).resolve().parents[1]/'PurePetsAdmin/Features/Providers/AdminProviderAccountingView.swift').read_text()

class ProviderAccountingApexUX(unittest.TestCase):
    def test_picker_searches_provider_id_name_and_profile(self):
        self.assertIn('private var providerPickerSheet:',SRC)
        self.assertIn('localizedStandardContains',SRC)
        self.assertIn('provider.phone',SRC)
        self.assertIn('provider.providerType',SRC)
        self.assertIn('filteredProviderDirectory',SRC)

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
        self.assertIn('fetchCommissionReport(forProviderID: cleanID)',SRC)
        self.assertIn('fetchApplications',SRC)

    def test_existing_audit_and_filters_remain(self):
        for name in ['ledgerStreamSection(isRegular:', 'copyExecutiveSummary()', 'LedgerStatusFilter', 'LedgerSortOption', 'auditedLedgerCard(record:']:
            self.assertIn(name,SRC)

if __name__=='__main__': unittest.main()
