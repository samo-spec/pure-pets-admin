"""Source contracts for the compact Live System disclosure."""
from pathlib import Path
import unittest
s=(Path(__file__).resolve().parents[1]/"PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()
phone = s.split("private func phoneReadyContent(", 1)[1].split("private func tabletReadyContent(", 1)[0]
tablet = s.split("private func tabletReadyContent(", 1)[1].split("private func register(", 1)[0]
panel = s.split("private struct CommandPriorityDisclosure: View", 1)[1].split("// MARK: - POS", 1)[0]


class LiveSystemDisclosure(unittest.TestCase):
    def test_home_exposes_work_without_opening_navigation(self):
        for layout in (phone, tablet):
            self.assertLess(layout.index("priorityBoard("), layout.index("register("))
            self.assertEqual(layout.count("priorityBoard("), 1)
        self.assertIn("decision(first)", s)
        self.assertIn("ForEach(queue.work.dropFirst())", s)

    def test_panel_remains_collapsed_and_source_backed(self):
        self.assertIn("@State private var isExpanded = false", panel)
        self.assertIn("queue.status.title", panel)
        self.assertIn("queue.summary", panel)
        self.assertIn("CommandPriorityDisclosure(queue: liveSystemModel)", s)

    def test_disclosure_and_opening_a_route_are_separate(self):
        header, expanded = panel.split("if isExpanded {", 1)
        self.assertIn("isExpanded.toggle()", header)
        self.assertNotIn("onOpen(", header)
        self.assertIn("onOpen(signal)", expanded)
        self.assertIn("queue.work + queue.shortcuts", expanded)
        self.assertIn("reduceMotion ? nil", header)
        self.assertIn(".frame(minHeight: 56)", header)


if __name__ == "__main__":
    unittest.main()
