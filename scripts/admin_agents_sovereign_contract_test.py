from pathlib import Path
import unittest
s=(Path(__file__).resolve().parents[1]/'PurePetsAdmin/AgentSection/PPAgentsViewController.m').read_text()
class AgentContract(unittest.TestCase):
 def test_permissions(self):
  self.assertLess(s.index('[self evaluatePermissions];'),s.index('[self setupNavigation];'))
  self.assertIn('if (!self.canManage) return;',s.split('- (void)didTapAdd {')[1].split('}')[0])
 def test_workspace(self):
  for x in ('workspaceMetric','statusFilter.selectedSegmentIndex','[branches addObject:a.branchId]','hasLoadedAgents','loadFailed','systemLayoutSizeFittingSize:', 'UIAccessibilityIsReduceMotionEnabled()'):
   self.assertIn(x,s)
 def test_original_actions(self):
  for x in ('collectionWithPath:kPPAgentsCol','initWithAgent:agent','initWithAgent:nil','writeToggleAuditLog:agent newActive:newActive','[self.listenerRegistration remove]'):
   self.assertIn(x,s)
if __name__=='__main__': unittest.main()
