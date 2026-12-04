"""Source-level touch geometry guards; not a native layout test."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin/Providers"
class TouchGeometry(unittest.TestCase):
    def test_subscription_rail_fits_its_buttons(self):
        s = (ROOT / "PPProviderSubscriptionsViewController.m").read_text()
        self.assertIn("statusRailScrollView.heightAnchor constraintEqualToConstant:44", s)
        self.assertIn("button.heightAnchor constraintGreaterThanOrEqualToConstant:44", s)
    def test_plan_create_action(self):
        s = (ROOT / "PPProviderPlansViewController.m").read_text()
        self.assertIn("addPlanButton.heightAnchor constraintEqualToConstant:44.0", s)
    def test_feature_rail_and_refresh(self):
        s = (ROOT / "PPProviderFeatureAccessViewController.m").read_text()
        for target in ("_chipsScrollView.heightAnchor constraintEqualToConstant:44.0", "chip.heightAnchor constraintEqualToConstant:44.0", "refreshNavButton.widthAnchor constraintEqualToConstant:44.0", "refreshNavButton.heightAnchor constraintEqualToConstant:44.0"):
            self.assertIn(target, s)
if __name__ == "__main__":
    unittest.main()
