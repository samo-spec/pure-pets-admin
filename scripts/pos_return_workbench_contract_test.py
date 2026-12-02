"""Source contract checks for the return workbench; not runtime UI tests."""
from pathlib import Path
import unittest
source = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/POS/POSHistoryView.swift").read_text()
refund = source.split("struct POSRefundStudioSheet: View", 1)[1].split("// MARK: - POS Cancel / Void Confirmation Sheet", 1)[0]
dossier = source.split("struct POSTransactionDossier_iPhone: View", 1)[1].split("// MARK: - iPad Dual-Wing", 1)[0]

class ReturnWorkbench(unittest.TestCase):
    def test_native_condition_menu(self):
        self.assertIn("private func conditionPicker(for item: PPPOSCartItem)", refund)
        self.assertIn("return Menu {", refund)
        self.assertIn("ForEach(returnConditionOptions)", refund)
        self.assertIn("itemConditions[item.receiptLineID] = option.id", refund)
        self.assertIn("conditionPicker(for: item)", refund)
        self.assertIn(".accessibilityValue(Language.get(current.titleKey", refund)
        for key in ("sellable", "damaged", "expired", "quarantine"):
            self.assertIn('id: "' + key + '"', refund)
    def test_adaptive_modes_and_dock(self):
        self.assertIn("let modeLayout = dynamicTypeSize >= .xxxLarge", refund)
        self.assertIn("let dockLayout = typeSize >= .xxxLarge", dossier)
        self.assertIn("let isSelected = customReason == preset", refund)
    def test_preserved_gates(self):
        self.assertIn(".disabled(!canSubmit || viewModel.isSubmittingReversal)", refund)
        self.assertIn(".disabled(isCancelled || isRefunded)", dossier)
        self.assertIn(".disabled(refundDisabled)", dossier)
        self.assertIn("if !isLivePet && currentQty > 0", refund)

if __name__ == "__main__":
    unittest.main()
