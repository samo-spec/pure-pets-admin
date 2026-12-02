from pathlib import Path
import unittest

source = (Path(__file__).resolve().parents[1] / 'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()

class RemovedOverviewSections(unittest.TestCase):
    def test_removed_sections_absent_from_all_layouts(self):
        for name in ('CommandPriorityRunway', 'CommandAttentionLedgerRow', 'CommandSourceLedger', 'CommandSourceRow'):
            self.assertNotIn(name, source)

    def test_remaining_decks_present_once_per_layout(self):
        phone = source.split('private func readyContent(', 1)[1].split('private func tabletReadyContent(', 1)[0]
        ipad = source.split('private func tabletReadyContent(', 1)[1].split('private func tabletPair', 1)[0]
        for layout, overview in ((phone, "CommandEscalationHero"), (ipad, "TabletCommandOverview")):
            for name in (overview, 'CommandPOSDeck', 'CommandHotelDeck', 'CommandStockDeck', 'CommandQuickActionsDeck', 'CommandVeterinaryDeck', 'CommandAccountingSovereignCard'):
                self.assertEqual(layout.count(name+'('), 1, name)

    def test_operational_health_remains(self):
        for name in ('store.readiness.failedAreas', 'store.readiness.loadingAreas', 'CommandCenterSourcePanel', 'totalAttentionCount', 'route(signal.id)'):
            self.assertIn(name, source)

if __name__ == '__main__':
    unittest.main()
