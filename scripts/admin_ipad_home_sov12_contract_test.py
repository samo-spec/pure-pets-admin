from pathlib import Path
import unittest
s=(Path(__file__).resolve().parents[1]/'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
class TabletBoard(unittest.TestCase):
    def test_tablet_has_distinct_board_and_preserves_pos_priority(self):
        tablet=s.split('private func tabletReadyContent(',1)[1].split('private func tabletPair',1)[0]
        self.assertIn('TabletCommandOverview(',tablet)
        self.assertLess(tablet.index('CommandPOSDeck('),tablet.index('TabletCommandOverview('))
        self.assertNotIn('CommandEscalationHero(',tablet)
        for name in ('CommandPOSDeck','CommandStockDeck','CommandQuickActionsDeck','CommandAccountingSovereignCard','CommandHotelDeck','CommandVeterinaryDeck'):
            self.assertEqual(tablet.count(name+'('),1,name)
        self.assertIn('store.canAccessHotel',tablet)
    def test_tablet_live_system_is_collapsed_by_default(self):
        view=s.split('private struct TabletCommandOverview: View',1)[1].split('private struct CommandEscalationHero:',1)[0]
        self.assertIn('@State private var isExpanded = false',view)
        self.assertIn('isExpanded.toggle()',view)
        self.assertIn('if isExpanded',view)
        self.assertIn('onPrimary(signal)',view)
    def test_no_removed_sections(self):
        self.assertNotIn('CommandPriorityRunway',s)
        self.assertNotIn('CommandSourceLedger',s)
if __name__=='__main__': unittest.main()
