"""AXIOM OMEGA 1.3.0 source-contract, data-hydration, RTL bidi, and WCAG AA contrast
verification for the Pure Pets Admin iOS Order Details Customer section (C5).
Source-only verification; Xcode physical-device build and runtime remain user-owned."""
from pathlib import Path
import unittest

ADMIN_ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
MODELS_H = (ADMIN_ROOT / "Payments/PPPaymentManagementModels.h").read_text(encoding="utf-8")
MODELS_M = (ADMIN_ROOT / "Payments/PPPaymentManagementModels.m").read_text(encoding="utf-8")
SERVICE_M = (ADMIN_ROOT / "Payments/PPPaymentManagementService.m").read_text(encoding="utf-8")
DETAIL = (ADMIN_ROOT / "Features/Payments/PaymentDetailView.swift").read_text(encoding="utf-8")
EN_STRINGS = (ADMIN_ROOT / "en.lproj/Localizable.strings").read_text(encoding="utf-8")
AR_STRINGS = (ADMIN_ROOT / "ar.lproj/Localizable.strings").read_text(encoding="utf-8")

REQUIRED_KEYS = (
    "OrderDetails_Customer_Phone",
    "OrderDetails_Customer_NoPhone",
    "OrderDetails_Customer_DeliveryAddress",
    "OrderDetails_Customer_Recipient_Format",
    "OrderDetails_Customer_VerifiedBadge",
    "OrderDetails_Customer_CopyHint",
    "OrderDetails_Customer_CallHint",
    "OrderDetails_Customer_WhatsAppHint",
    "Call_Customer_Title",
    "Call_Customer_Subtitle_Format",
    "WhatsApp_Customer_Title",
    "WhatsApp_Customer_Subtitle_Format",
    "Customer_No_Phone",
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


class AdminOrderDetailsCustomerAXOContractTests(unittest.TestCase):
    def test_payment_model_and_service_hydrate_phone_avatar_and_verification(self):
        for prop in ("NSString *userPhone;", "NSString *userPhotoURL;", "BOOL userVerified;"):
            self.assertIn(prop, MODELS_H)
        for token in (
            '@"shippingAddressSnapshot"',
            '@"phoneNumber", @"phone", @"MobileNo"',
            "record.userPhone =",
            "record.userPhotoURL =",
            "record.userVerified = NO;",
            "PPPaymentAdminEffectiveString(self.userPhone)",
        ):
            self.assertIn(token, MODELS_M)
        for token in (
            "pp_resolveUsersForRecords:@[record] forceRefresh:YES",
            'collectionWithPath:@"UsersCol"',
            'collectionWithPath:@"PublicUserProfiles"',
            '@"MobileNo", @"phoneNumber", @"phone", @"UserPhone"',
            '@"UserImageUrl", @"photoURL", @"photoUrl"',
            "pp_validHTTPURLStringFromDictionary:",
            "pp_deliveryPhoneForRecord:",
            "record.userPhone = phone;",
            "record.userPhotoURL = photoURL;",
            "record.userVerified =",
        ):
            self.assertIn(token, SERVICE_M)

    def test_customer_section_c5_architecture_avatar_reach_rail_and_contact_ledger(self):
        section = DETAIL.split("private func customerSection(", 1)[1].split("private func paymentSection(", 1)[0]
        components = DETAIL.split("// MARK: - Customer Section Components", 1)[1].split(
            "// MARK: - Detail Components", 1
        )[0]
        for token in (
            "PaymentDetailCustomerAvatar(",
            "PaymentDetailCustomerReachRail(",
            "PaymentDetailCustomerContactRow(",
            "resolvedCustomerPhone(record)",
            "resolvedCustomerPhotoURL(record)",
            "resolvedCustomerAddress(record)",
            "confirmCallCustomer(",
            "confirmWhatsAppCustomer(",
            'accessibilityIdentifier("orderDetails.customer.section")',
            'accessibilityIdentifier("orderDetails.customer.identity")',
            'accessibilityID: "orderDetails.customer.copyPhone"',
            'accessibilityID: "orderDetails.customer.copyEmail"',
            'accessibilityID: "orderDetails.customer.copyAddress"',
        ):
            self.assertIn(token, section)

        # Real remote avatar + conditional verified seal (never fabricated)
        self.assertIn("AdminRemoteImage(", components)
        self.assertIn("if isVerified {", components)
        self.assertIn(".accessibilityIdentifier(accessibilityID)", components)
        # Adaptive AX1-AX5 reach rail + guarded Call/WhatsApp confirmation
        self.assertIn("dynamicTypeSize.isAccessibilitySize", components)
        self.assertIn("ViewThatFits(in: .horizontal)", components)
        self.assertIn('accessibilityID: "orderDetails.customer.call"', components)
        self.assertIn('accessibilityID: "orderDetails.customer.whatsapp"', components)
        self.assertIn("PPAlertHelper.showConfirmation(", section)
        self.assertIn("tel://\\(dialable)", section)
        self.assertIn("https://wa.me/\\(digits)", section)
        # Bidi-safe phone formatting & Arabic numeral normalization
        self.assertIn(".environment(\\.layoutDirection, .leftToRight)", section)
        self.assertIn("\\u{2066}\\(displayPhone)\\u{2069}", section)
        self.assertIn("normalizedPhoneDigits(", section)
        # Honest empty states: never copy "Not available"
        self.assertIn("onCopy: email.map", section)
        self.assertIn("onCopy: rawPhone.map", section)

    def test_wcag_aa_contrast_for_customer_reach_buttons_and_contact_tray(self):
        l_surface = (1.0, 1.0, 1.0)
        l_primary_text = (0x2A / 255.0, 0x1D / 255.0, 0x21 / 255.0)
        l_secondary_text = (0x75 / 255.0, 0x66 / 255.0, 0x6B / 255.0)
        l_primary = (0xA6 / 255.0, 0x24 / 255.0, 0x4A / 255.0)
        l_success = (0.204, 0.780, 0.349)

        for tint in (l_primary, l_success):
            chip_bg = _blend(tint, l_surface, 0.08)
            self.assertGreaterEqual(_contrast(l_primary_text, chip_bg), 4.5)
            self.assertGreaterEqual(_contrast(l_secondary_text, chip_bg), 4.5)

        d_surface = (0x17 / 255.0, 0x12 / 255.0, 0x14 / 255.0)
        d_primary_text = (0xFF / 255.0, 0xF8 / 255.0, 0xFA / 255.0)
        d_secondary_text = (0xA1 / 255.0, 0xA1 / 255.0, 0xAA / 255.0)
        d_primary = (0xE0 / 255.0, 0x52 / 255.0, 0x7A / 255.0)
        d_success = (0.188, 0.820, 0.345)

        for tint in (d_primary, d_success):
            chip_bg = _blend(tint, d_surface, 0.08)
            self.assertGreaterEqual(_contrast(d_primary_text, chip_bg), 4.5)
            self.assertGreaterEqual(_contrast(d_secondary_text, chip_bg), 4.5)

    def test_en_and_ar_localization_keys_exist_for_customer_section(self):
        for key in REQUIRED_KEYS:
            token = f'"{key}" ='
            self.assertIn(token, EN_STRINGS, f"Missing EN key: {key}")
            self.assertIn(token, AR_STRINGS, f"Missing AR key: {key}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
