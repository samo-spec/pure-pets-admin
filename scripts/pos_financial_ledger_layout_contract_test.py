"""Source-level layout regression checks; not device visual QA."""
from pathlib import Path
import unittest
SOURCE = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/POS/POSHistoryView.swift").read_text()
class FinancialLedgerLayout(unittest.TestCase):
    def test_financial_summary_precedes_customer(self):
        page = SOURCE.split("struct POSTransactionDossier_iPhone: View",1)[1].split("// MARK: - iPad Dual-Wing",1)[0]
        self.assertLess(page.index("DossierFinancialCard("),page.index("DossierCustomerCard("))
    def test_refund_summary_precedes_line_editor(self):
        page = SOURCE.split("struct POSRefundStudioSheet: View",1)[1].split("// MARK: - POS Cancel / Void Confirmation Sheet",1)[0]
        self.assertLess(page.index("refundSummarySection"),page.index("itemSelectionSection"))
        self.assertNotIn("ScrollView(.horizontal, showsIndicators: false)",page)
        self.assertIn("dynamicTypeSize.isAccessibilitySize ? 1 : 2",page)
        self.assertIn(".accessibilityAddTraits(isSelected ? .isSelected : [])",page)
    def test_void_consequence_precedes_receipt(self):
        page = SOURCE.split("struct POSCancelConfirmationSheet: View",1)[1]
        self.assertLess(page.index("financialReversalHero"),page.index("dossierIdentityCard"))
        self.assertIn("dynamicTypeSize.isAccessibilitySize ? 1 : 2",page)
if __name__ == "__main__":
    unittest.main()
