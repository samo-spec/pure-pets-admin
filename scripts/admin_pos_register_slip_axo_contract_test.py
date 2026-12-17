"""Source-contract checks for AXIOM OMEGA CommandPOSDeck S6 emerging register slip; not native build/runtime proof."""
from pathlib import Path
import unittest

SRC = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()
POS = SRC.split("private struct CommandPOSDeck: View", 1)[1].split("private struct CommandPOSHomeFigures: View", 1)[0]


class POSRegisterSlipAXOContractTests(unittest.TestCase):
    def test_flat_bottom_inset_slip_connected_to_cta(self):
        self.assertIn("registerSlipShape", POS)
        self.assertIn("UnevenRoundedRectangle(", POS)
        self.assertIn("bottomLeadingRadius: 0", POS)
        self.assertIn("bottomTrailingRadius: 0", POS)
        self.assertIn("slipHorizontalInset", POS)
        self.assertIn("VStack(alignment: .leading, spacing: 0)", POS)
        self.assertIn(".padding(.horizontal, slipHorizontalInset)", POS)
        self.assertIn(".padding(.bottom, -4)", POS)
        self.assertIn(".zIndex(0)", POS)
        self.assertIn(".zIndex(1)", POS)
        self.assertIn("return isRegular ? 11 : 9", POS)

    def test_shared_assembly_in_both_iphone_and_ipad_layouts(self):
        self.assertGreaterEqual(POS.count("registerConsole"), 3)
        self.assertIn("if dynamicTypeSize.isAccessibilitySize { return 5 }", POS)

    def test_preserved_pos_routes_shortcuts_and_identifiers(self):
        for token in [
            "registerLedger",
            "shiftSummary",
            "registerActions",
            'onRoute("pos")',
            'onRoute("posHistory")',
            'onRoute("proformaInvoices")',
            'onRoute("wantedPets")',
            "home.pos.salesDisclosure",
            "home.pos.startSale",
            "admin.command.pos.card",
            "home.pos.quickScan",
            "home.pos.supportingActionsDisclosure",
        ]:
            self.assertIn(token, POS)

    def test_accessibility_contrast_dark_mode_and_motion_guards(self):
        self.assertIn("@Environment(\\.colorScheme)", POS)
        self.assertIn("@Environment(\\.colorSchemeContrast)", POS)
        self.assertIn("@Environment(\\.accessibilityReduceMotion)", POS)
        self.assertIn("reduceMotion ? nil : .spring(", POS)
        self.assertNotIn("repeatForever", POS)


if __name__ == "__main__":
    unittest.main(verbosity=2)
