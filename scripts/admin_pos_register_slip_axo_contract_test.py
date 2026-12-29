"""Source contracts for the shared Home sales card, action order and branch scope."""
from pathlib import Path
import unittest

SRC = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()
POS = SRC.split("private struct CommandPOSDeck: View", 1)[1].split("private struct CommandPOSHomeFigures: View", 1)[0]


class HomeRegisterContractTests(unittest.TestCase):
    def test_sales_card_precedes_payments_then_supporting_actions(self):
        body = POS.split("var body: some View {", 1)[1].split("private func hasFigures", 1)[0]
        self.assertEqual(body.count("registerLedger(displayed)"), 1)
        self.assertLess(body.index("registerLedger(displayed)"), body.index("payments"))
        self.assertLess(body.index("payments"), body.index("supportingActions(displayed)"))
        self.assertIn("displayed.canReadHistory", body)
        self.assertIn("if displayed.canRegister", POS)
        self.assertNotIn("registerSlipShape", POS)
        self.assertNotIn(".padding(.bottom, -4)", POS)

    def test_shared_assembly_in_both_iphone_and_ipad_layouts(self):
        for name, boundary in (("phoneReadyContent", "tabletReadyContent"), ("tabletReadyContent", "register")):
            home = SRC.split("private func " + name + "(", 1)[1].split("private func " + boundary + "(", 1)[0]
            self.assertEqual(home.count("priorityBoard("), 1)
            self.assertEqual(home.count("register(width:"), 1)
            self.assertLess(home.index("priorityBoard("), home.index("register(width:"))
            self.assertLess(home.index("register(width:"), home.index("inventory(width:"))
        self.assertIn("dynamicTypeSize.isAccessibilitySize", POS)
        self.assertIn("ViewThatFits(in: .horizontal)", POS)

    def test_figures_and_actions_belong_to_the_current_shift(self):
        scope = POS.split("private func isCurrent(", 1)[1].split("private func synchronizeSales(", 1)[0]
        self.assertIn("displayed == scope", scope)
        self.assertIn("displayed == boundScope", scope)
        current = POS.split("private func hasFigures(", 1)[1].split("private func registerLedger(", 1)[0]
        self.assertIn("isCurrent(displayed)", current)
        self.assertIn("telemetryStore.activeBranchID == displayed.branchID", current)
        self.assertIn("isDateInToday", current)
        for action in ("openRegister", "openReceipts", "openProforma", "presentQuickExpense"):
            impl = POS.split("private func " + action + "(", 1)[1].split("private func ", 1)[0]
            self.assertIn("isCurrent(displayed)", impl)
        for route in ("payments", "delivery", "fulfillment"):
            self.assertIn('case "' + route + '": return store.canOpen' + route.title(), SRC)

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
        self.assertIn("withAnimation(reduceMotion ? nil :", POS)
        self.assertNotIn("repeatForever", POS)


if __name__ == "__main__":
    unittest.main(verbosity=2)
