from pathlib import Path
import unittest

source = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()

class AttentionContract(unittest.TestCase):
    def test_retired_overview_runway_does_not_render(self):
        self.assertNotIn("CommandPriorityRunway", source)
        self.assertNotIn("CommandAttentionLedgerRow", source)

    def test_attention_is_distinct_from_permitted_shortcuts(self):
        queue = source.split("private struct CommandPriorityQueue", 1)[1].split("private extension", 1)[0]
        self.assertIn(r"routes.filter(\.isAttentionBearing)", queue)
        self.assertIn("!$0.isAttentionBearing", queue)
        self.assertIn("seen.insert($0.id).inserted", queue)
        self.assertIn("lhs.tier < rhs.tier", queue)
        self.assertIn("lhs.urgency > rhs.urgency", queue)
        self.assertIn("status == .noReportedIssues", queue)
        self.assertNotIn("totalAttentionCount", source)
        self.assertNotIn(".reduce(", queue)
        self.assertIn('signal.id == "pharmacy" ? "accessories" : signal.id', queue)

    def test_route_still_belongs_to_current_branch_and_snapshot(self):
        callback = source.split("private var openPriority:", 1)[1].split("private func priorityBoard", 1)[0]
        self.assertIn("displayedBranch == branchContext.activeBranch?.branchID", callback)
        self.assertIn("store.snapshot.signals.contains(signal)", callback)
        self.assertIn("route(signal.id)", callback)

if __name__ == "__main__":
    unittest.main()
