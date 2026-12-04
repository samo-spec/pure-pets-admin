from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[1]
class VisibleProviderAlerts(unittest.TestCase):
    def test_plan_menu_routes_through_helper_and_keeps_actions(self):
        s = (ROOT / "PurePetsAdmin/Providers/PPProviderPlansViewController.m").read_text()
        start = s.index("- (void)pp_presentPlanDetailViewController:(PPProviderPlan *)plan {")
        menu = s[start:s.index("- (void)pp_togglePlanStatus:", start)]
        self.assertIn("PPAlertHelper showOptionsIn:", menu)
        self.assertNotIn("UIAlertController", menu)
        for action in ("pp_togglePlanStatus:plan", "pp_presentEditPlanForm:plan", "pp_confirmDeletePlan:plan", "self.canManage"):
            self.assertIn(action, menu)
        start = s.index("- (void)pp_confirmDeletePlan:(PPProviderPlan *)plan {")
        confirm = s[start:s.index("- (void)pp_deletePlan:", start)]
        self.assertIn("PPAlertHelper showDestructiveConfirmationIn:", confirm)
        self.assertIn("pp_deletePlan:plan", confirm)
    def test_review_validation_routes_through_helper(self):
        s = (ROOT / "PurePetsAdmin/Features/Providers/ProvidersView.swift").read_text()
        start = s.index("private struct ProviderReviewDecisionSheet: View")
        sheet = s[start:s.index("// MARK: - Document Inspection", start)]
        self.assertNotIn(".alert(", sheet)
        self.assertIn("PPAlertHelper.showWarning(", sheet)
        for contract in ("Providers_RejectReasonRequired", "Providers_ChangesReasonRequired", "expectedVersion: currentVersion", "viewModel.submitReview("):
            self.assertIn(contract, sheet)
if __name__ == "__main__":
    unittest.main()
