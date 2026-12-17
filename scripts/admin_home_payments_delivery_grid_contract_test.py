"""Source-contract checks for the AXIOM OMEGA Payments & Delivery grid; not native build/runtime proof."""
from pathlib import Path
import unittest

SRC = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()
GRID_TILE = SRC.split("private struct CommandLaunchpadGridTile: View", 1)[1].split("private struct CommandKPITrayCellPressStyle: ButtonStyle", 1)[0]
KPI_TRAY = SRC.split("private struct CommandLaunchpadKPITrayCell: View", 1)[1].split("private struct CommandPaymentsDeliveryLaunchpad: View", 1)[0]
LAUNCHPAD = SRC.split("private struct CommandPaymentsDeliveryLaunchpad: View", 1)[1].split("private struct CommandQuickActionsDeck: View", 1)[0]


class PaymentsDeliveryGridContractTests(unittest.TestCase):
    def test_ipad_preserves_bento_grid_and_other_devices_use_g3_kpi_tray(self):
        self.assertIn("if isTablet {\n                    tabletGridContent\n                } else {\n                    CommandLaunchpadKPITray(items: items, onRoute: onRoute)\n                }", LAUNCHPAD)
        self.assertIn("CommandLaunchpadGridTile(", LAUNCHPAD)
        self.assertNotIn("CommandQuickActionCard(", LAUNCHPAD)
        self.assertIn("admin.paymentsDelivery.kpiTray", KPI_TRAY)
        self.assertIn("Capsule()", KPI_TRAY)
        self.assertIn("dynamicTypeSize.isAccessibilitySize", KPI_TRAY)

    def test_rbac_routes_and_signals_preserved(self):
        for token in (
            "if canOpenPayments",
            "if canOpenDelivery",
            "if canOpenFulfillment",
            'tag: "payments"',
            'tag: "delivery"',
            'tag: "fulfillment"',
            "onRoute(item.tag)",
            "paymentSignal?.count",
            "deliverySignal?.count",
            "fulfillmentSignal?.count",
            "admin.command.paymentsDelivery",
        ):
            self.assertIn(token, LAUNCHPAD)

    def test_adaptive_zero_orphan_and_accessibility_reflow(self):
        self.assertIn("usesSingleColumnReflow", LAUNCHPAD)
        self.assertIn("usesThreeColumnBand", LAUNCHPAD)
        self.assertIn("dynamicTypeSize.isAccessibilitySize", LAUNCHPAD)
        self.assertIn("Array(items.dropFirst())", LAUNCHPAD)
        self.assertIn("compactSingleLine: true", LAUNCHPAD)
        self.assertIn(".lineLimit(singleLine ? 1 : nil)", GRID_TILE)
        self.assertIn(".fixedSize(horizontal: false, vertical: true)", LAUNCHPAD)
        self.assertIn("maxHeight: .infinity, alignment: .topLeading", GRID_TILE)

    def test_visual_craft_rtl_contrast_and_motion_safety(self):
        self.assertIn('Image(systemName: "chevron.forward")', GRID_TILE)
        self.assertIn("CommandHeaderPressStyle()", GRID_TILE)
        self.assertIn("contrast == .increased", GRID_TILE)
        self.assertIn("contrast == .increased", KPI_TRAY)
        self.assertIn("colorScheme == .dark", GRID_TILE)
        self.assertIn("colorScheme == .dark", KPI_TRAY)
        self.assertIn("monospacedDigit()", GRID_TILE)
        self.assertIn("monospacedDigit()", KPI_TRAY)
        self.assertIn("admin.paymentsDelivery.\\(item.id)", GRID_TILE)
        self.assertIn("admin.paymentsDelivery.\\(item.id)", KPI_TRAY)
        self.assertNotIn("repeatForever", GRID_TILE + KPI_TRAY + LAUNCHPAD)


if __name__ == "__main__":
    unittest.main(verbosity=2)
