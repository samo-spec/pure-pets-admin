from pathlib import Path
import unittest

source = (Path(__file__).resolve().parents[1] / 'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()

class RemovedOverviewSections(unittest.TestCase):
    def test_removed_sections_absent_from_all_layouts(self):
        for name in ('CommandPriorityRunway', 'CommandAttentionLedgerRow', 'CommandSourceLedger', 'CommandSourceRow'):
            self.assertNotIn(name, source)

    def test_remaining_decks_present_once_per_layout(self):
        phone = source.split('private func phoneReadyContent(', 1)[1].split('private func tabletReadyContent(', 1)[0]
        ipad = source.split('private func tabletReadyContent(', 1)[1].split('private func register(', 1)[0]
        for layout, actions in ((phone, "CommandQuickActionsDeck"), (ipad, "CommandTabletQuickActionGrid")):
            for name in ("priorityBoard", "register", "boarding", "inventory", actions, "veterinary", "accounting"):
                self.assertEqual(layout.count(name + '('), 1, name)
        shared = source.split("private func register(", 1)[1].split("private var roleDisplayName:", 1)[0]
        for deck in ("CommandPOSDeck", "CommandStockDeck", "CommandHotelDeck", "CommandAccountingSovereignCard", "CommandVeterinaryDeck"):
            self.assertEqual(shared.count(deck + '('), 1, deck)

    def test_operational_health_remains(self):
        for name in ("store.readiness.failedAreas", "store.readiness.loadingAreas", "CommandCenterSourcePanel",
                     "CommandPriorityQueue", "route(signal.id)", "isShowingSourceIssueDetails = true"):
            self.assertIn(name, source)
        phases = source.split("private func phaseContent(", 1)[1].split("private var priorityQueue:", 1)[0]
        self.assertNotIn("EmptyView()", phases)
        self.assertIn("AdminCommandCenter_NoAccess_Title", phases)
        self.assertIn("AdminCommandCenter_Retry", phases)


if __name__ == '__main__':
    unittest.main()
