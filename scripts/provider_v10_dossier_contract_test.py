import unittest
from pathlib import Path
root=Path(__file__).resolve().parents[1]/"PurePetsAdmin"
s=(root/"Features/Providers/ProvidersView.swift").read_text()
b=(root/"BranchSection/PPBranchSelectionGateView.swift").read_text()
class Contract(unittest.TestCase):
 def test_no_invented_subscription_actions(self):
  self.assertIn('subscriptionWorkspace?["canManage"]',s)
  self.assertNotIn('case "active": return ["change_plan", "pause", "renew", "cancel"]',s)
 def test_empty_commercial_data(self):
  self.assertIn('commercialValues.contains',s)
 def test_unknown_percentage(self):
  self.assertNotIn('totalCount)) * 100) : 100',s)
 def test_safe_snapshot(self):
  self.assertNotIn('application.planSnapshot as! [String : Any]',s)
 def test_branch_authority(self):
  self.assertIn('contextStore.selectBranch(branch)',b)
  self.assertIn('contextStore.availableBranches.contains',b)
if __name__=="__main__": unittest.main()
