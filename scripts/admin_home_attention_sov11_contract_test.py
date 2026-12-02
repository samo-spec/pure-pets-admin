from pathlib import Path
import unittest

source = (Path(__file__).resolve().parents[1] / "PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift").read_text()

class AttentionContract(unittest.TestCase):
    def test_retired_overview_runway_does_not_render(self):
        self.assertNotIn("CommandPriorityRunway", source)
        self.assertNotIn("CommandAttentionLedgerRow", source)

    def test_attention_summary_and_routes_remain(self):
        self.assertIn("store.snapshot.signals.filter(\\.isAttentionBearing)", source)
        self.assertIn("totalAttentionCount", source)
        self.assertIn("onPrimary: { signal in route(signal.id) }", source)

if __name__ == "__main__":
    unittest.main()
