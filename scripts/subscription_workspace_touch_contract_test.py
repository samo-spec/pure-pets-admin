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
        source = (ROOT.parent / "Features/Providers/ProvidersView.swift").read_text()
        editor = source.split("public struct AdminProviderFeaturesView: View",1)[1]
        refresh = editor.split("private var searchAndControlHorizon",1)[1].split("private var sectorCarouselBar",1)[0]
        self.assertIn(".frame(width: 44, height: 44)",refresh)
        self.assertIn(".disabled(viewModel.isLoading || viewModel.isRefreshing)",refresh)
        rail = editor.split("private var sectorCarouselBar",1)[1].split("private func",1)[0]
        self.assertGreaterEqual(rail.count(".frame(minHeight: 44)"),2)
        self.assertIn(".isSelected",rail)
if __name__ == "__main__":
    unittest.main()
