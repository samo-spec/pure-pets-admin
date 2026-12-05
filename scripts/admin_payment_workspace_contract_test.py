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
 def test_delivery_handoff_uses_authenticated_staff(self):
  route=(root/"Shared/Routing/AdminRoute.swift").read_text()
  guard=detail.split("private func companyDeliveryFocus(for record:",1)[1].split("private var canManagePayments",1)[0]
  self.assertNotIn("PPAdminSessionSnapshot()",guard)
  self.assertIn("PPStaffAuth.shared().cachedCurrentStaff",guard)
  self.assertIn("staff.isActive()",guard)
  self.assertIn("staff.hasAnyPermission(AdminRoute.delivery.requiredPermissions)",guard)
  self.assertIn("canOpenCompanyDeliveries",guard)
  self.assertIn('"payments.manage"',route.split('case .delivery: return ["delivery.view"',1)[1].split("]",1)[0])
 def test_delivery_handoff_preserves_exact_order_and_status(self):
  delivery=(root/"Features/Delivery/DeliveryListView.swift").read_text()
  guard=detail.split("private func companyDeliveryFocus(for record:",1)[1].split("private var canOpenCompanyDeliveries",1)[0]
  for required in ('fulfillment.status.lowercased() == "delivery_requested"','fulfillment.parentOrderID == record.orderId','!fulfillment.fulfillmentID.isEmpty','requestID: fulfillment.fulfillmentID, orderID: record.orderId'):
   self.assertIn(required,guard)
  self.assertIn("AdminDeliveryListView(initialOrderFocus: focus)",detail)
  self.assertIn("viewModel.openFocusedOrder(initialOrderFocus)",delivery)
  self.assertIn("dossier.record.orderID == focus.orderID",delivery)
  self.assertIn('dossier.record.authority == "FULFILLMENT_V1"',delivery)
if __name__=="__main__":unittest.main()
