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
 def test_subscription_action_sheet_layout_direction_and_bidi(self):
  sheet = s.split('private struct ProviderSubscriptionActionSheet: View {', 1)[1].split('// MARK: - Structured Findings', 1)[0]
  self.assertIn(r'.environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)', sheet)
  self.assertIn(r'.environment(\.locale, Locale(identifier: isRTL ? "ar_QA" : "en_QA"))', sheet)
  self.assertIn('.multilineTextAlignment(.leading)', sheet)
  self.assertIn(r'\u{2068}\(partnerName)\u{2069}', sheet)
  self.assertIn('String(format: "%d/500", trimmedCount)', sheet)
  plan_row = s.split('private struct ProviderPlanSelectionRow: View {', 1)[1].split('private struct ProviderSubscriptionActionSheet:', 1)[0]
  self.assertIn('providerLocalizedBillingInterval(', plan_row)
  self.assertNotIn('Text("· \\(interval)")', plan_row)
if __name__=="__main__": unittest.main()
