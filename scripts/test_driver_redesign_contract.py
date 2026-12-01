import unittest
from pathlib import Path
root=Path(__file__).resolve().parents[1]/"PurePetsAdmin"
c=(root/"Delivery/PPDriverWorkspaceViewController.m").read_text()
s=(root/"Features/Delivery/DeliveryListView.swift").read_text()
s=s[s.index("public struct PPDriverTaskCardModel"):]
class DriverRedesign(unittest.TestCase):
 def test_no_duplicate_empty_message(self):
  self.assertIn("Driver_V10_Empty_New_Title",c)
  self.assertIn("if (![headline isEqualToString:body])",c)
 def test_no_fake_order_reference(self):
  self.assertNotIn("#PP-TASK",s)
 def test_unverified_not_pending(self):
  self.assertIn("availabilityVerified",c)
  self.assertIn("Driver_V10_Readiness_Unverified",c)
 def test_pending_command_recovery(self):
  self.assertIn("if (self.submitting || self.pendingCommand) return;",c)
 def test_private_customer_name(self):
  self.assertIn("self.customerName = self.isMine ?",s)
if __name__=="__main__": unittest.main()
