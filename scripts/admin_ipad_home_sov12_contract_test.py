from pathlib import Path
import unittest
s=(Path(__file__).resolve().parents[1]/'PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift').read_text()
class TabletBoard(unittest.TestCase):
    def test_tablet_has_distinct_board_and_preserves_register_access(self):
        tablet = s.split('private func tabletReadyContent(', 1)[1].split('private func register(', 1)[0]
        self.assertLess(tablet.index('priorityBoard('), tablet.index('register('))
        self.assertIn('decisionLayout {', tablet)
        self.assertIn('stockLayout {', tablet)
        self.assertIn('careLayout {', tablet)
        self.assertIn('CommandTabletQuickActionGrid(', tablet)
        self.assertNotIn('CommandQuickActionsDeck(', tablet)
        self.assertIn('store.canAccessHotel', tablet)

    def test_resizing_and_large_type_keep_a_single_child_owner(self):
        policy = s.split('private struct CommandTabletLayout', 1)[1].split('struct AdminCommandCenterScreenView', 1)[0]
        self.assertIn('width >= 880 && typeSize < .xxLarge', policy)
        self.assertIn('width >= 960 && typeSize < .xxLarge', policy)
        self.assertIn('AnyLayout(HStackLayout', policy)
        self.assertIn('AnyLayout(VStackLayout', policy)
        self.assertIn('width - decisionWidth - gutter', policy)
        self.assertIn('admin.command.home.ipad.primaryAction', s)
        self.assertIn('admin.command.home.ipad.situation', s)

    def test_no_removed_sections(self):
        self.assertNotIn('CommandPriorityRunway',s)
        self.assertNotIn('CommandSourceLedger',s)
if __name__=='__main__': unittest.main()
