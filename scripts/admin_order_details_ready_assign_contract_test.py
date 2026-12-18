"""Source-contract verification for Pure Pets Admin iOS Order Details updates:
1. Tight vertical rhythm under the Order Number label while preserving a 44pt tap target.
2. Rich line-item metadata (unit price, quantity, line total, variants, SKU, AX1-AX5 reflow).
3. Official Pure Pets owned orders only: background auto-request delivery using default
   Users app branch -> backend dossier/accept -> 'Assign delivery' slide CTA -> canonical
   DeliveryDriverPickerSheet presentation without modifying backend contracts.
Source-only verification; Xcode physical-device build/runtime remain user-owned."""
from pathlib import Path
import unittest

ADMIN_ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
DETAIL = (ADMIN_ROOT / "Features/Payments/PaymentDetailView.swift").read_text(encoding="utf-8")
DELIVERY = (ADMIN_ROOT / "Features/Delivery/DeliveryListView.swift").read_text(encoding="utf-8")
EN_STRINGS = (ADMIN_ROOT / "en.lproj/Localizable.strings").read_text(encoding="utf-8")
AR_STRINGS = (ADMIN_ROOT / "ar.lproj/Localizable.strings").read_text(encoding="utf-8")

REQUIRED_KEYS = (
    "OrderDetails_Item_UnitPrice_Format",
    "OrderDetails_Item_SKU_Format",
    "PaymentMgmt_OfficialFulfillment_Action_AssignDelivery",
    "PaymentMgmt_OfficialFulfillment_AssignDelivery_Subtitle",
    "PaymentMgmt_SlideAction_AssignDelivery",
    "PaymentMgmt_SlideAction_ReleaseAssignDelivery",
    "PaymentMgmt_SlideAction_A11yHint_AssignDelivery",
    "PaymentMgmt_OfficialFulfillment_AutoRequestDelivery_Note",
    "PaymentMgmt_OfficialFulfillment_PreparingDelivery",
    "PaymentMgmt_OfficialFulfillment_AssignDelivery_Success",
    "PaymentMgmt_OfficialFulfillment_AssignDelivery_Unavailable",
)


class AdminOrderDetailsReadyAssignContractTests(unittest.TestCase):
    def test_order_reference_tight_vertical_spacing_preserves_min_touch_target(self):
        block = DETAIL.split("private func orderReferenceControl(", 1)[1].split("private func receiptStatus(", 1)[0]
        self.assertIn("VStack(alignment: .leading, spacing: 1)", block)
        self.assertIn(".frame(minHeight: AdminTouchTarget.minimum, alignment: .leading)", block)
        # Ensure minHeight is applied to the outer VStack, not the inner HStack
        inner_hstack = block.split("HStack(spacing: 7)", 1)[1].split("}", 1)[0]
        self.assertNotIn("AdminTouchTarget.minimum", inner_hstack)

    def test_item_rows_render_rich_pricing_quantity_variant_and_sku_metadata(self):
        row = DETAIL.split("private struct PaymentDetailItemRow: View {", 1)[1].split(
            "private struct PaymentDetailActionButton: View {", 1
        )[0]
        for token in (
            "let unitPriceText: String?",
            "let lineTotalText: String?",
            "let variantSummary: String?",
            "let sku: String?",
            "OrderDetails_Item_UnitPrice_Format",
            "OrderDetails_Item_SKU_Format",
            "quantityCapsule",
            "secondaryDetailsRow",
            "dynamicTypeSize.isAccessibilitySize",
            "combinedAccessibilityLabel",
        ):
            self.assertIn(token, row)
        for parser in (
            "orderItemDouble(",
            "orderItemQuantityValue(",
            "orderItemUnitPrice(",
            "orderItemLineTotal(",
            "orderItemCurrency(",
            "orderItemVariantSummary(",
            "orderItemSKU(",
        ):
            self.assertIn(parser, DETAIL)

    def test_official_owned_ready_orders_auto_request_delivery_and_present_driver_sheet(self):
        # Strictly scoped to official Pure Pets owned fulfillments
        self.assertIn("PPFulfillmentService.isOfficialPlatformFulfillment(fulfillment)", DETAIL)
        self.assertIn("isOfficialAutoAssignStage(", DETAIL)
        self.assertIn('return ["assign_delivery"]', DETAIL)
        # Slide title & prompts updated to Assign delivery
        self.assertIn('"assign_delivery": "PaymentMgmt_OfficialFulfillment_Action_AssignDelivery"', DETAIL)
        self.assertIn('PaymentMgmt_SlideAction_AssignDelivery', DETAIL)
        self.assertIn('PaymentMgmt_SlideAction_ReleaseAssignDelivery', DETAIL)
        # Default Users app branch resolution matches Infra ConsumerStockConfig + consumer stock flags
        self.assertIn('collection("AppConfigCol").document("ConsumerStockConfig")', DETAIL)
        self.assertIn("fetchPickupOptions(for: currentFulfillment, afterBranchID: nil)", DETAIL)
        self.assertIn("$0.isConsumerAppStock && $0.isActive", DETAIL)
        # Preserves existing Infra callables without new backend endpoints
        self.assertIn('action: "request_delivery"', DETAIL)
        self.assertIn("PPFulfillmentService.shared().refreshFulfillmentFromServer(", DETAIL)
        self.assertIn("PPDeliveryService.shared().fetchDossier(requestID: requestID)", DETAIL)
        self.assertIn('dossier.record.allowedAction(named: "ACCEPT_AND_ASSIGN")', DETAIL)
        self.assertIn('dossier.record.allowedAction(named: "ASSIGN")', DETAIL)
        self.assertIn('dossier.record.authority == "COMPANY_DELIVERY_REQUEST"', DETAIL)
        self.assertIn('dossier.record.allowedAction(named: "ACCEPT")', DETAIL)
        self.assertIn("PPDeliveryService.shared().execute(", DETAIL)
        # Canonical accept-delivery driver sheet reused cleanly
        self.assertIn("struct DeliveryDriverPickerSheet: View {", DELIVERY)
        self.assertNotIn("private struct DeliveryDriverPickerSheet: View {", DELIVERY)
        self.assertIn("DeliveryDriverPickerSheet(", DETAIL)
        self.assertIn(".sheet(isPresented: $presentingDriverPicker)", DETAIL)

    def test_en_and_ar_localization_keys_exist_for_all_new_copy(self):
        for key in REQUIRED_KEYS:
            token = f'"{key}" ='
            self.assertIn(token, EN_STRINGS, f"Missing EN key: {key}")
            self.assertIn(token, AR_STRINGS, f"Missing AR key: {key}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
