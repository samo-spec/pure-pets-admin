"""Bounded source regression checks, not runtime evidence."""
from pathlib import Path
import unittest
root=Path(__file__).resolve().parents[1]/"PurePetsAdmin"
pay=(root/"Features/Payments/PaymentListView.swift").read_text()
detail=(root/"Features/Payments/PaymentDetailView.swift").read_text()
shell=(root/"App/AdminAppShell.swift").read_text()
class Workspace(unittest.TestCase):
 def test_list_request_fences(self):
  self.assertIn("requestGeneration",pay)
  self.assertGreaterEqual(pay.count("self.requestGeneration == generation"),2)
  self.assertIn("!isRefreshing",pay)
 def test_all_filter(self):
  self.assertIn('key == "all" ? nil',pay)
  self.assertIn('selectedStatusFilter ?? "all"',pay)
  self.assertIn("PaymentMgmt_Filter_AllStatuses",pay)
 def test_destructive_actions_not_primary(self):
  self.assertEqual(detail.count('isPrimary: index == 0 && action != "reject" && action != "cancel_request"'),2)
 def test_authority_retained(self):
  for r in ("pointOfSale","pointOfSaleHistory","fulfillment","payments","paymentSettings","delivery","driverWorkspace","settings","account"):
   self.assertIn("router.present(."+r+", session: session)",shell)
  for r in ("requestOfficialAction(action)","requestOfficialInitializationAction(action)","requestLegacyAction(action)","canManagePayments"):
   self.assertIn(r,detail)
if __name__=="__main__":unittest.main()
