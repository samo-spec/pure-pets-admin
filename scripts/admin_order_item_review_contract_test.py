"""Source checks for Admin order routing. Device and backend tests run independently."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
DETAIL = (ROOT / "Features/Payments/PaymentDetailView.swift").read_text()
LIST = (ROOT / "Features/Payments/PaymentListView.swift").read_text()
MODEL = (ROOT / "Payments/PPPaymentManagementModels.m").read_text()
SERVICE = (ROOT / "Payments/PPPaymentManagementService.m").read_text()
OFFICIAL = (ROOT / "Fulfillment/PPFulfillmentService.m").read_text()


class OrderRouting(unittest.TestCase):
    def test_wholesale_is_not_retail(self):
        self.assertIn('dictionary[@"orderType"]', MODEL)
        self.assertIn('[record.rawStatus isEqualToString:@"accepted_for_processing"]', MODEL)
        self.assertIn('if (record.wholesaleRequest)', MODEL)
        self.assertIn('guard !record.wholesaleRequest, record.fulfillmentVersion != 1', DETAIL)
        self.assertIn('if (record.wholesaleRequest ||', SERVICE)
        self.assertIn('POS_WholesaleAwaitingCheckout', DETAIL)
        self.assertIn('if !record.wholesaleRequest { paymentSection(record) }', DETAIL)
        self.assertIn('if record.wholesaleRequest { return Language.get("OrderFlow_Wholesale"', LIST)
        self.assertIn('item["groupQuantity"]', DETAIL)
        self.assertIn('item["lineTotalMinor"]', DETAIL)

    def test_delivery_custody(self):
        check = MODEL.split('+ (BOOL)canMarkOrderShippedStatus:', 1)[1].split('- (BOOL)canConfirmHandover', 1)[0]
        self.assertNotIn("isProcessingLikeStatus", check)
        self.assertIn('@"delivery_assigned", @"awaiting_handover"', check)
        self.assertIn('canMarkOrderShippedStatus:self.deliveryStatus', MODEL)
        self.assertIn('case .ready: return "order_mark_ready"', DETAIL)
        self.assertIn('else if record.canConfirmHandover', DETAIL)
        self.assertIn('legacyActions(for: current).contains(action)', DETAIL)
        self.assertIn('FIRFunctionsErrorCodeFailedPrecondition', SERVICE)

    def test_review_submission_and_accessibility(self):
        self.assertIn('record.officialOrderItems', DETAIL)
        self.assertIn('Set(parsed.map(\\.id)).count == parsed.count', DETAIL)
        self.assertIn('in: 0...line.ordered', DETAIL)
        self.assertIn('$0.approved == $0.ordered || !$0.reason.isEmpty', DETAIL)
        self.assertIn('draft.rejectsAll ? "reject" : "accept"', DETAIL)
        self.assertIn('isEnabled: draft.canSubmit && !model.isBusy', DETAIL)
        self.assertIn('.interactiveDismissDisabled(model.officialActionInFlight)', DETAIL)
        self.assertIn('.accessibilityValue(String.localizedStringWithFormat', DETAIL)
        self.assertIn('.animation(reduceMotion ? nil', DETAIL)
        self.assertEqual(OFFICIAL.count('itemReview ? @"review_items" : safeAction'), 2)
        self.assertEqual(DETAIL.count('itemReview: rows, commandID: commandID'), 2)

    def test_localized_decisions_and_placeholders(self):
        def values(lang):
            source = (ROOT / (lang + ".lproj") / "Localizable.strings").read_text()
            pairs = re.findall(r'^"((?:OrderFlow_|OrderReview_)\w+)"\s*=\s*"([^"]+)";', source, re.M)
            self.assertEqual(len(dict(pairs)), len(pairs))
            self.assertTrue({"OrderFlow_Wholesale", "OrderReview_reason", "OrderReview_approve",
                             "OrderReview_slideReject", "OrderFlow_Refresh"} <= set(dict(pairs)))
            return {k: re.findall(r"%(?:ld|d|@)", v) for k, v in pairs}
        self.assertEqual(values("ar"), values("en"))


if __name__ == "__main__":
    unittest.main()
