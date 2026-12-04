import unittest
from pathlib import Path
root=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
s=(root/'Delivery/PPDriverWorkspaceViewController.m').read_text()
class AssignedDeliveryLayout(unittest.TestCase):
 def test_header_has_preferred_compact_height(self):
  self.assertIn('topBar.heightAnchor constraintEqualToConstant:48',s)
  self.assertIn('navigationHeight.priority = UILayoutPriorityDefaultHigh',s)
  self.assertIn('self.table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever',s)
 def test_queue_count_requires_verified_response(self):
  self.assertIn('self.queueVerified = NO;',s)
  self.assertIn('self.queueVerified = YES;',s)
  self.assertIn('if (!self.queueVerified)',s)
 def test_feedback_and_lane_navigation_remain_present(self):
  self.assertIn('[header addArrangedSubview:self.feedback]',s)
  self.assertIn('[self.service load:parameters completion:',s)
  self.assertIn('epoch != self.generation || ![self sessionMatches]',s)
  self.assertIn('[self laneTapped:self.laneButtons[1]]',s)
 def test_visible_initial_loading(self):
  self.assertIn('[self message:@"Driver_Loading" retry:NO];',s)
  self.assertIn('self.table.tableHeaderView = header;',s)
if __name__=='__main__': unittest.main()
