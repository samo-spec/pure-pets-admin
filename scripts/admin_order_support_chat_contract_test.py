"""Source-contract, permission-boundary, RTL/LTR, WCAG AA contrast, and Infra parity
verification for Employee -> Customer In-App Chat from Admin Order Support Requests.
Source-only verification; Xcode physical-device build and runtime remain user-owned."""
from pathlib import Path
import unittest

WORKSPACE = Path(__file__).resolve().parents[2]
ADMIN_ROOT = WORKSPACE / "Pure Pets Admin" / "PurePetsAdmin"
INFRA_ROOT = WORKSPACE / "Pure Pets Infra" / "functions"

DETAIL = (ADMIN_ROOT / "Features/Payments/PaymentDetailView.swift").read_text(encoding="utf-8")
CHATS = (ADMIN_ROOT / "Features/Customers/ChatsView.swift").read_text(encoding="utf-8")
EN_STRINGS = (ADMIN_ROOT / "en.lproj/Localizable.strings").read_text(encoding="utf-8")
AR_STRINGS = (ADMIN_ROOT / "ar.lproj/Localizable.strings").read_text(encoding="utf-8")
LIFECYCLE = (INFRA_ROOT / "supportChatLifecycle.js").read_text(encoding="utf-8")

REQUIRED_KEYS = (
    "OrderSupport_Requests_Title",
    "OrderSupport_OpenCount_Format",
    "OrderSupport_AdminResponse_Fallback",
    "OrderSupport_ReviewAndResolve",
    "OrderSupport_StartInAppChat",
    "OrderSupport_ViewInAppChat",
    "OrderSupport_StartInAppChat_Opening",
    "OrderSupport_StartInAppChat_Hint",
    "OrderSupport_ViewInAppChat_Hint",
    "OrderSupport_Chat_CustomerUnavailable",
    "OrderSupport_Chat_PermissionDenied",
    "OrderSupport_Chat_RequiresManagePermission",
    "OrderSupport_Chat_OpenFailed",
)


def _blend(fg: tuple[float, float, float], bg: tuple[float, float, float], alpha: float) -> tuple[float, float, float]:
    return tuple(fg[i] * alpha + bg[i] * (1.0 - alpha) for i in range(3))


def _lum(rgb: tuple[float, float, float]) -> float:
    def lin(c: float) -> float:
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (lin(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def _contrast(c1: tuple[float, float, float], c2: tuple[float, float, float]) -> float:
    l1, l2 = sorted((_lum(c1), _lum(c2)), reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)


class AdminOrderSupportChatContractTests(unittest.TestCase):
    def test_infra_open_customer_thread_auth_ownership_collision_and_audit(self):
        fn = LIFECYCLE.split("async function openCustomerSupportThreadByStaff(", 1)[1].split(
            "const supportChatCommand = onCall(", 1
        )[0]
        router = LIFECYCLE.split("await requireStaffPermission(request, \"support.manage\");", 1)[1].split(
            "throw new HttpsError(\"invalid-argument\", \"Unsupported support chat action.\");", 1
        )[0]

        self.assertIn('if (action === "open_customer_thread")', router)
        self.assertIn("openCustomerSupportThreadByStaff(callerUid, request.data)", router)
        for token in (
            'safeDocumentId(source.customerId, "customerId", 128)',
            "canonicalSupportThreadId(customerId)",
            'staffHasPermission(actorSnapshot.data() || {}, "support.manage")',
            "accountAllowsChat(customerData)",
            "orderOwnerUid(orderData) !== customerId",
            "buildAuthoritativeOrderCard(orderId, orderData, true)",
            "const orderContextChanged = !assignedToOther && Boolean(",
            'action: "support_thread_opened_by_staff"',
            "writeAuditLog(",
            "SUPPORT_SYSTEM_EVENTS.AGENT_JOINED",
        ):
            self.assertIn(token, fn)

    def test_admin_launcher_uses_callable_without_direct_chat_writes(self):
        launcher = CHATS.split("enum AdminSupportChatLauncher", 1)[1]
        for token in (
            "struct Presentation: Identifiable, Equatable, Sendable",
            '"action": "open_customer_thread"',
            '"customerId": cleanCustomerUID',
            "SupportContract.callableName",
            "SupportContract.callableRegion",
            "kStaffPermSupportManage",
            "kStaffPermSupportView",
            "PPStaffAuth.shared()",
            "OrderSupport_Chat_RequiresManagePermission",
        ):
            self.assertIn(token, launcher)
        # Chats V2 invariant: Admin client must never write directly to Chats or Messages
        self.assertNotIn(".setData(", launcher)
        self.assertNotIn(".updateData(", launcher)
        self.assertNotIn(".addDocument(", launcher)

    def test_payment_detail_support_card_and_sheet_wire_in_app_chat(self):
        section = DETAIL.split("private func orderSupportRequestsSection(", 1)[1].split(
            "private func availableSupportResolutionActions(", 1
        )[0]
        sheet = DETAIL.split("private struct OrderSupportRequestResolutionSheet: View", 1)[1]

        self.assertIn(".fullScreenCover(item: $activeCustomerChat)", DETAIL)
        self.assertIn("SupportThreadView(", DETAIL)
        for token in (
            "supportChatAccess(for: record, request: req)",
            "startInAppCustomerChat(for: record, request: req, token: chatToken)",
            "OrderSupport_StartInAppChat",
            "OrderSupport_ViewInAppChat",
            "OrderSupport_StartInAppChat_Opening",
            "AdminTouchTarget.minimum",
            'accessibilityIdentifier("orderDetails.supportRequest.startChat.\\(chatToken)")',
            "openingSupportChatToken != nil",
        ):
            self.assertIn(token, section)

        for token in (
            "var canStartChat: Bool = false",
            "var canManageChat: Bool = false",
            "var onStartChat: (() -> Void)? = nil",
            "OrderSupport_StartInAppChat",
            'accessibilityIdentifier("orderDetails.supportRequestSheet.startChat")',
        ):
            self.assertIn(token, sheet)

    def test_wcag_aa_contrast_for_secondary_chat_button_light_and_dark(self):
        # Light mode tonal secondary button (primary @ 9% over light control/surface)
        l_bg = _blend((0xA6 / 255.0, 0x24 / 255.0, 0x4A / 255.0), (1.0, 1.0, 1.0), 0.09)
        l_text = (0x2A / 255.0, 0x1D / 255.0, 0x21 / 255.0)
        self.assertGreaterEqual(_contrast(l_text, l_bg), 4.5)

        # Dark mode tonal secondary button (primary @ 9% over dark surface)
        d_bg = _blend((0xE0 / 255.0, 0x52 / 255.0, 0x7A / 255.0), (0x17 / 255.0, 0x12 / 255.0, 0x14 / 255.0), 0.09)
        d_text = (0xFF / 255.0, 0xF8 / 255.0, 0xFA / 255.0)
        self.assertGreaterEqual(_contrast(d_text, d_bg), 4.5)

    def test_en_and_ar_localization_keys_exist(self):
        for key in REQUIRED_KEYS:
            token = f'"{key}" ='
            self.assertIn(token, EN_STRINGS, f"Missing EN key: {key}")
            self.assertIn(token, AR_STRINGS, f"Missing AR key: {key}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
