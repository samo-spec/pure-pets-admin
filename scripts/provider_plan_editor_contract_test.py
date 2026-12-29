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
        self.assertIn("payload = [self pp_editablePlanPayload:existingPlan]", body)
        self.assertIn("if (!payload) return", body)
        new = body[body.index("if (!existingPlan)"):body.index('payload[@"name"]')]
        for key in ("providerType", "status", "costType", "currency", "features"):
            self.assertIn('@"' + key + '":', new)
        self.assertNotIn('@"id"', new)
        for key in ("name", "costValue", "priceAmount", "billingInterval", "platformCommissionRate"):
            self.assertIn('payload[@"' + key + '"] =', body)

    def test_edit_preserves_plan_identity_terms_and_loaded_features(self):
        start = SOURCE.index("- (NSMutableDictionary *)pp_editablePlanPayload:")
        edit = SOURCE[start:SOURCE.index("- (void)pp_togglePlanStatus:", start)]
        self.assertIn("if (!PPPlanMayManage()) return nil", edit)
        self.assertIn("if (!plan) return [NSMutableDictionary dictionary]", edit)
        self.assertIn("!plan.featureDocumentsLoaded", edit)
        self.assertIn("plan.featureDocuments.count < plan.features.count", edit)
        self.assertIn('@"id": plan.planID', edit)
        self.assertNotIn('@"planId"', edit)
        for key in ("providerType", "status", "name", "description", "code", "costType", "costValue",
                    "priceAmount", "currency", "billingInterval", "platformCommissionRate", "trialDays",
                    "percentageBasis", "percentageCustomLabel", "rank", "recommended", "features"):
            self.assertIn('@"' + key + '":', edit)

    def test_save_request_id_and_response_plan_id_are_distinct(self):
        service = (ROOT / "PurePetsAdmin/Providers/PPProviderService.m").read_text()
        save = service[service.index("- (void)savePlan:"):service.index("- (void)deletePlan:")]
        self.assertIn('HTTPSCallableWithName:@"saveProviderPlan"', save)
        self.assertIn("callWithObject:planData", save)
        self.assertIn('data[@"planId"]', save)
        submit = SOURCE[SOURCE.index("- (void)pp_savePlanPayload:"):SOURCE.index("- (void)pp_confirmDeletePlan:")]
        self.assertIn('![payload[@"id"] length]', submit)
        self.assertIn("savePlan:payload", submit)

    def test_archiving_is_a_partial_update_and_deletion_requires_known_zero(self):
        start = SOURCE.index("- (void)pp_togglePlanStatus:")
        toggle = SOURCE[start:SOURCE.index("- (NSUInteger)pp_planCountForType:", start)]
        self.assertIn('pp_savePlanPayload:@{@"id":plan.planID, @"isActive":@(!isActive)}', toggle)
        self.assertNotIn("deletePlan:", toggle)
        start = SOURCE.index("- (void)pp_deletePlan:")
        delete = SOURCE[start:SOURCE.index("@end", start)]
        self.assertIn('!count || count.integerValue != 0 || ![plan.status.lowercaseString isEqual:@"inactive"]', delete)
        self.assertIn("PPPlanMayManage()", delete)
        self.assertIn("deletePlan:plan.planID", delete)

    def test_editor_keeps_validation_feedback_and_keyboard_access(self):
        start = SOURCE.index("@implementation PPProviderPlanEditViewController")
        body = SOURCE[start:SOURCE.index("@end", start)]
        for token in ("PPAlertHelper showWarningIn:self", "keyboardLayoutGuide.topAnchor", "UIScrollView", "Providers_Plans_NameEn", "Providers_Plans_NameAr", "Providers_Plans_Price", "Providers_Plans_CommissionRate", "commission > 100.0", "nameEn.length == 0", "UIKeyboardTypeDecimalPad", "accessibilityLabel", "adjustsFontForContentSizeCategory", "onSave"):
            self.assertIn(token, body)
        self.assertNotIn("UIAlertController", body)
if __name__ == "__main__":
    unittest.main()
