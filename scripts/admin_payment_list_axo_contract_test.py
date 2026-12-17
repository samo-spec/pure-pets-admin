"""Source-contract checks for AXIOM OMEGA Payment Management Cockpit; not native build/runtime proof."""
from pathlib import Path
import unittest

SRC = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/Payments/PaymentListView.swift").read_text()


class PaymentListAXOContractTests(unittest.TestCase):
    def test_preserved_service_and_filter_fences(self):
        self.assertIn("requestGeneration", SRC)
        self.assertGreaterEqual(SRC.count("self.requestGeneration == generation"), 2)
        self.assertIn("!isRefreshing", SRC)
        self.assertIn('key == "all" ? nil', SRC)
        self.assertIn('selectedStatusFilter ?? "all"', SRC)
        self.assertIn("PaymentMgmt_Filter_AllStatuses", SRC)
        self.assertIn("AdminPaymentDetailView(orderID: orderID, session: session)", SRC)

    def test_interactive_triage_tray_and_scroll_synced_rail(self):
        self.assertIn("admin.payments.triageTray", SRC)
        self.assertIn("toggleMetricTriage(", SRC)
        self.assertIn("PaymentTriageSegmentPosition", SRC)
        self.assertIn("UnevenRoundedRectangle", SRC)
        self.assertNotIn(".clipShape(RoundedRectangle(cornerRadius: 20", SRC)
        self.assertIn("ScrollViewReader", SRC)
        self.assertIn("proxy.scrollTo(target, anchor: .center)", SRC)
        self.assertIn("clearAllFilters()", SRC)

    def test_payment_method_signal_cached_formatters_and_ipad_grid(self):
        self.assertIn("PPPaymentAdminDisplayTitleForPaymentMethod", SRC)
        self.assertIn("PaymentListFormatters", SRC)
        self.assertIn("currencyCache", SRC)
        self.assertIn("relativeDateCache", SRC)
        self.assertIn("usesRegularGrid", SRC)
        self.assertIn("LazyVGrid(", SRC)

    def test_accessibility_rtl_and_motion_invariants(self):
        self.assertIn('Image(systemName: "chevron.forward")', SRC)
        self.assertIn("accessibilityReduceMotion", SRC)
        self.assertIn("colorSchemeContrast", SRC)
        self.assertIn("dynamicTypeSize.isAccessibilitySize", SRC)
        self.assertIn("monospacedDigit()", SRC)
        self.assertNotIn("repeatForever", SRC)


if __name__ == "__main__":
    unittest.main(verbosity=2)
