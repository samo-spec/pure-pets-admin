from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "PurePetsAdmin/Providers/PPProviderPlansViewController.m").read_text()
class PlanEditorContract(unittest.TestCase):
    def test_native_editor_replaces_system_form(self):
        start = SOURCE.index("- (void)pp_showPlanInputFormForType:(NSString *)providerType existingPlan:")
        body = SOURCE[start:SOURCE.index("- (void)pp_savePlanPayload:", start)]
        self.assertNotIn("UIAlertController", body)
        self.assertIn("PPProviderPlanEditViewController", body)
        self.assertIn("pp_savePlanPayload:payload", body)
        self.assertIn("self.canManage", body)
        for key in ("planId", "providerType", "status", "name", "costType", "costValue", "priceAmount", "currency", "billingInterval", "platformCommissionRate", "features"):
            self.assertIn('payload[@"' + key + '"]', body)
    def test_editor_keeps_validation_feedback_and_keyboard_access(self):
        start = SOURCE.index("@implementation PPProviderPlanEditViewController")
        body = SOURCE[start:SOURCE.index("@end", start)]
        for token in ("PPAlertHelper showWarningIn:self", "keyboardLayoutGuide.topAnchor", "UIScrollView", "Providers_Plans_NameEn", "Providers_Plans_NameAr", "Providers_Plans_Price", "Providers_Plans_CommissionRate", "commission > 100.0", "nameEn.length == 0", "UIKeyboardTypeDecimalPad", "accessibilityLabel", "adjustsFontForContentSizeCategory", "onSave"):
            self.assertIn(token, body)
        self.assertNotIn("UIAlertController", body)
if __name__ == "__main__":
    unittest.main()
