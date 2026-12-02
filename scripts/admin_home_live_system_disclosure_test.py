"""Source contracts for the compact Live System disclosure."""
from pathlib import Path
import unittest
s=(Path(__file__).resolve().parents[1]/"PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()
phone=s.split("private func readyContent(",1)[1].split("private func tabletReadyContent(",1)[0]
tablet=s.split("private func tabletReadyContent(",1)[1].split("private func tabletPair",1)[0]
hero=s.split("private struct CommandEscalationHero: View",1)[1].split("private struct CommandLoadSpine: View",1)[0]
class LiveSystemDisclosure(unittest.TestCase):
    def test_pos_precedes_live_system_on_both_layouts(self):
        for layout, view in ((phone, "CommandEscalationHero("), (tablet, "TabletCommandOverview(")):
            self.assertLess(layout.index("CommandPOSDeck("),layout.index(view))
            self.assertEqual(layout.count(view),1)
    def test_collapsed_default_and_truthful_summary(self):
        self.assertIn("@State private var isExpanded = false",hero)
        self.assertIn("if isExpanded {",hero)
        self.assertIn("model.situation.title",hero.split("private var disclosureHeader",1)[1].split("private var expandedContent",1)[0])
        self.assertIn("model.situation.tone",hero.split("private var disclosureHeader",1)[1].split("private var expandedContent",1)[0])
    def test_disclosure_and_primary_route_are_separate(self):
        header=hero.split("private var disclosureHeader",1)[1].split("private var expandedContent",1)[0]
        expanded=hero.split("private var expandedContent",1)[1].split("private var heroCardBody",1)[0]
        self.assertIn("isExpanded.toggle()",header)
        self.assertNotIn("onPrimary(",header)
        self.assertIn("onPrimary(primary)",expanded)
        self.assertIn("heroCardBody",expanded)
        self.assertIn("reduceMotion ? nil",header)
        self.assertIn(".frame(minHeight: 44)",header)
if __name__=="__main__": unittest.main()
