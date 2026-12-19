#!/usr/bin/env python3
"""
AXIOM OMEGA 1.3.0 Contract & Parity Verification Suite for Admin iOS Delivery Details
(`DeliveryDossierSheet` in DeliveryListView.swift + PPDeliveryService.{h,m})
and Admin iOS Delivery Access Notification Routing.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
VIEW = (ROOT / "Features/Delivery/DeliveryListView.swift").read_text(encoding="utf-8")
SVC_H = (ROOT / "Delivery/PPDeliveryService.h").read_text(encoding="utf-8")
SVC_M = (ROOT / "Delivery/PPDeliveryService.m").read_text(encoding="utf-8")
EN = (ROOT / "en.lproj/Localizable.strings").read_text(encoding="utf-8")
AR = (ROOT / "ar.lproj/Localizable.strings").read_text(encoding="utf-8")
APP_DELEGATE = (ROOT / "AppDelegate.m").read_text(encoding="utf-8")
SCENE_DELEGATE = (ROOT / "SceneDelegate.m").read_text(encoding="utf-8")
ADMIN_ROUTE = (ROOT / "Shared/Routing/AdminRoute.swift").read_text(encoding="utf-8")
DETAIL_VC = (ROOT / "NotificationsSection/NotificationDetailViewController.m").read_text(encoding="utf-8")


class AdminDeliveryDossierParityTests(unittest.TestCase):
    def test_service_parses_full_dossier_manifest_and_metadata(self):
        for symbol in [
            "@interface PPDeliveryManifestItem",
            "manifestAvailable",
            "manifestTotalLineCount",
            "manifestTruncated",
            "manifestItems",
            "paymentMethod",
            "fulfillmentID",
            "branchID",
            "podRequirements",
        ]:
            self.assertIn(symbol, SVC_H, f"Missing header symbol: {symbol}")
        for impl in [
            "@implementation PPDeliveryManifestItem",
            '_paymentMethod = PPDeliveryString(source[@"paymentMethod"])',
            '_manifestAvailable =',
            '_podRequirements = [PPDeliveryDictionary(source[@"podRequirements"]) copy]',
        ]:
            self.assertIn(impl, SVC_M, f"Missing implementation in PPDeliveryService.m: {impl}")

    def test_android_pro_dossier_parity_structure_present(self):
        for token in [
            "private enum DeliveryDossierPage",
            "case route, commands, record",
            "private struct DeliveryDossierMapPreviewSheet",
            "private func unifiedMissionHero(",
            "private func dossierTabBar(",
            "private func routeToolsCard(",
            "private func manifestCard(",
            "private func commandsTabContent(",
            "private func recordTabContent(",
            "Delivery_Dossier_CopyRef",
            "Delivery_Dossier_CallDriver",
            "Delivery_Dossier_OperatorNote_Title",
            "AdminRemoteImage(urlString: urlString",
        ]:
            self.assertIn(token, VIEW, f"Missing dossier parity structure: {token}")

    def test_concrete_bugs_fixed(self):
        # 1. Returned status handled in badge, color, text, and closed queue
        self.assertIn('"returned"', VIEW)
        self.assertIn('Delivery_Dossier_Status_Returned', VIEW)
        # 2. COD uses deliveryMoneyText (never maps 0.00 to Free Delivery)
        self.assertIn('deliveryMoneyText(cod["expectedAmount"] as? NSNumber', VIEW)
        self.assertIn('deliveryMoneyText(cod["collectedAmount"] as? NSNumber', VIEW)
        # 3. Address deduplication prefers formattedAddress/fullAddress/address first
        self.assertIn('for primaryKey in ["formattedAddress", "fullAddress", "address"]', VIEW)
        # 4. Command incident rendered at top of dossier ScrollView (before dossierContent)
        cmd_idx = VIEW.index("if let incident = viewModel.commandIncident")
        content_idx = VIEW.index("dossierContent(dossier)")
        self.assertLess(cmd_idx, content_idx, "commandIncident must be pinned above dossierContent")
        # 5. SheetDismissButton meets 44x44 HIG minimum
        dismiss_section = VIEW.split("private struct SheetDismissButton", 1)[1].split("struct DeliveryDriverPickerSheet", 1)[0]
        self.assertIn(".frame(width: 44, height: 44)", dismiss_section)
        self.assertNotIn(".frame(width: 34, height: 34)", dismiss_section)
        # 6. Operator reason is forwarded to PPDeliveryService execute
        self.assertIn("reason: (cleanedReason?.isEmpty == false) ? cleanedReason : nil", VIEW)
        # 7. Semantic AdminSurface colors in deliveryStatusColor (no raw .green/.blue/.orange/.red)
        color_fn = VIEW.split("private func deliveryStatusColor(", 1)[1].split("private func deliveryStatusText(", 1)[0]
        self.assertIn("AdminSurface.emerald", color_fn)
        self.assertIn("AdminSurface.amber", color_fn)
        self.assertIn("AdminSurface.crimson", color_fn)
        for forbidden in ["return .green", "return .blue", "return .orange", "return .red"]:
            self.assertNotIn(forbidden, color_fn)

    def test_all_new_localization_keys_exist_in_en_and_ar(self):
        new_keys = [
            "Delivery_Dossier_Tab_Route",
            "Delivery_Dossier_Tab_Commands",
            "Delivery_Dossier_Tab_Record",
            "Delivery_Dossier_CopyRef",
            "Delivery_Dossier_CopiedRef",
            "Delivery_Dossier_Step_Pickup",
            "Delivery_Dossier_Step_Transit",
            "Delivery_Dossier_Step_Deliver",
            "Delivery_Dossier_Step_Close",
            "Delivery_Dossier_StepCounter_Format",
            "Delivery_Dossier_RouteTools_Title",
            "Delivery_Dossier_MapPreview",
            "Delivery_Dossier_OpenMaps",
            "Delivery_Dossier_CopyCoords",
            "Delivery_Dossier_CoordsCopied",
            "Delivery_Dossier_NoCoords",
            "Delivery_Dossier_CallDriver",
            "Delivery_Dossier_DriverLive_Format",
            "Delivery_Dossier_Manifest_Title",
            "Delivery_Dossier_Manifest_Count_Format",
            "Delivery_Dossier_Manifest_Truncated_Format",
            "Delivery_Dossier_PaymentMethod",
            "Delivery_Dossier_CashDue",
            "Delivery_Dossier_CashSettled",
            "Delivery_Dossier_NoCashRequired",
            "Delivery_Dossier_COD_CollectedAt",
            "Delivery_Dossier_COD_Variance",
            "Delivery_Dossier_COD_ReconciledBy",
            "Delivery_Dossier_POD_OTP",
            "Delivery_Dossier_POD_OTPVerified",
            "Delivery_Dossier_POD_OTPUnverified",
            "Delivery_Dossier_POD_Signature",
            "Delivery_Dossier_POD_PhotosTitle",
            "Delivery_Dossier_OperatorNote_Title",
            "Delivery_Dossier_OperatorNote_Placeholder",
            "Delivery_Dossier_OperatorNote_Required",
            "Delivery_Dossier_NoCommands_Title",
            "Delivery_Dossier_NoCommands_Subtitle",
            "Delivery_Dossier_EligibleFunnel_Format",
            "Delivery_Dossier_FulfillmentID",
            "Delivery_Dossier_BranchID",
            "Delivery_Dossier_OpenCommands",
            "Delivery_Dossier_Status_Returned",
            "Delivery_Dossier_BluePlate_Format",
        ]
        for key in new_keys:
            pattern = re.compile(rf'"{re.escape(key)}"\s*=')
            self.assertRegex(EN, pattern, f"Missing EN key: {key}")
            self.assertRegex(AR, pattern, f"Missing AR key: {key}")

    def test_admin_ios_notification_routing_for_partner_and_delivery_access(self):
        self.assertIn('pp_deliveryAccessRequestUIDFromNotificationPayload:', APP_DELEGATE)
        self.assertIn('PPAdminRouteToDeliveryAccessRequestNotification', APP_DELEGATE)
        self.assertIn('providers.manage', APP_DELEGATE)
        self.assertIn('PUIDPOFFICILAL20262214', APP_DELEGATE)
        self.assertIn('routeToDeliveryAccessRequestUID:', SCENE_DELEGATE)
        self.assertIn('case deliveryAccessRequest(String)', ADMIN_ROUTE)
        self.assertIn('pp_deliveryAccessRequestUIDFromNotificationPayload:', DETAIL_VC)
        self.assertIn('pp_partnerApplicationIDFromNotificationPayload:', DETAIL_VC)


if __name__ == "__main__":
    unittest.main()
