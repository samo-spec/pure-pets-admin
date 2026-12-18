"""AXIOM OMEGA 1.3.0 source-contract, RTL physical-coordinate, and WCAG contrast
verification for the direct-pinned AdminPaymentDetailView slide action button.
Source-only verification; physical-device rendering and drag runtime remain separate."""
from pathlib import Path
import unittest

ADMIN_ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
SHARED = (ADMIN_ROOT / "Shared/Components/AdminSharedComponents.swift").read_text(encoding="utf-8")
DETAIL = (ADMIN_ROOT / "Features/Payments/PaymentDetailView.swift").read_text(encoding="utf-8")

SLIDE_BUTTON = SHARED.split("struct AdminSlideActionButton: View {", 1)[1]
PINNED_BAR = DETAIL.split("private func pinnedSlideAction(", 1)[1].split("private func legacyActions(", 1)[0]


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


class AdminPaymentDetailSlideAXOContractTests(unittest.TestCase):
    def test_parent_deck_and_boxed_footer_are_removed_and_slide_is_pinned_directly(self):
        # Parent deck wrapper inside AdminSlideActionButton is gone
        self.assertNotIn("private var slideControl: some View", SLIDE_BUTTON)
        self.assertIn("slideTrack", SLIDE_BUTTON)
        # Old boxed footer dock in PaymentDetailView is replaced by direct safeAreaInset pinning
        self.assertNotIn("bottomStatusActionDock(", DETAIL)
        self.assertIn(".safeAreaInset(edge: .bottom, spacing: 0)", DETAIL)
        self.assertIn("pinnedSlideAction(record)", DETAIL)
        self.assertIn(".padding(.horizontal, AdminSpacing.md)", PINNED_BAR)
        self.assertNotIn("AdminSurface.hairline", PINNED_BAR)
        self.assertIn('accessibilityIdentifier("orderDetails.statusActionDock")', PINNED_BAR)
        # Preserved official/initialization/legacy action routing & permission guard
        self.assertIn("canManagePayments", PINNED_BAR)
        self.assertIn("requestOfficialInitializationAction(action)", PINNED_BAR)
        self.assertIn("requestOfficialAction(action)", PINNED_BAR)
        self.assertIn("requestLegacyAction(action)", PINNED_BAR)

    def test_arabic_rtl_slide_direction_and_physical_coordinates_are_deterministic(self):
        # Explicit LTR physical geometry container prevents SwiftUI/UIKit double-flip in Arabic RTL
        self.assertIn(".environment(\\.layoutDirection, .leftToRight)", SLIDE_BUTTON)
        self.assertIn("let rtl = isRTL", SLIDE_BUTTON)
        # Thumb & progress curtain anchor to physical trailing (RIGHT) in RTL and leading (LEFT) in LTR
        self.assertIn("ZStack(alignment: rtl ? .trailing : .leading)", SLIDE_BUTTON)
        self.assertIn("alignment: rtl ? .trailing : .leading", SLIDE_BUTTON)
        # Stationary named coordinate space eliminates moving-local-origin drag jitter
        self.assertIn('let coordinateSpaceName = "adminSlideTrack.\\(actionID)"', SLIDE_BUTTON)
        self.assertIn(".coordinateSpace(name: coordinateSpaceName)", SLIDE_BUTTON)
        self.assertIn("DragGesture(minimumDistance: 4, coordinateSpace: .named(coordinateSpaceName))", SLIDE_BUTTON)
        # RTL drags right->left (negative physical dx) and moves thumb leftward (-dragOffset)
        self.assertIn("let distance = rtl ? -value.translation.width : value.translation.width", SLIDE_BUTTON)
        self.assertIn(".offset(x: rtl ? -dragOffset : dragOffset)", SLIDE_BUTTON)
        # Directional arrows & chevrons point along the slide direction
        self.assertIn('nearCompletion ? "checkmark" : (rtl ? "arrow.left" : "arrow.right")', SLIDE_BUTTON)
        self.assertIn('rtl ? "chevron.left.2" : "chevron.right.2"', SLIDE_BUTTON)
        # Text restores semantic direction so Arabic punctuation and layout stay native
        self.assertGreaterEqual(SLIDE_BUTTON.count(".environment(\\.layoutDirection, rtl ? .rightToLeft : .leftToRight)"), 3)

    def test_integrated_copy_safety_fences_and_accessibility_invariants(self):
        for token in (
            "Text(title)",
            "Text(slidePrompt)",
            "Text(releasePrompt)",
            "Text(progressText)",
            "didFireThresholdHaptic",
            "UIImpactFeedbackGenerator(style: .rigid).impactOccurred()",
            "guard dragIntent == currentIntent else",
            "dynamicTypeSize.isAccessibilitySize",
            "accessibilityButton",
            ".accessibilityRepresentation",
            "accessibilityReduceMotion",
            "colorSchemeContrast",
            "scenePhase",
            'accessibilityIdentifier("admin.slideAction.\\(actionID)")',
        ):
            self.assertIn(token, SLIDE_BUTTON)
        # No continuous background animation drain
        self.assertNotIn("repeatForever", SLIDE_BUTTON)
        self.assertNotIn("TimelineView", SLIDE_BUTTON)

    def test_ipad_and_landscape_compact_width_bounds_and_rotation_invalidation(self):
        for token in (
            "@Environment(\\.horizontalSizeClass)",
            "@Environment(\\.verticalSizeClass)",
            "UIDevice.current.userInterfaceIdiom == .pad",
            "isCompactLandscape",
            "maxControlWidth",
            ".frame(maxWidth: maxControlWidth)",
            ".frame(maxWidth: .infinity, alignment: .center)",
            ".onChange(of: horizontalSizeClass)",
            ".onChange(of: verticalSizeClass)",
        ):
            self.assertIn(token, SLIDE_BUTTON)

    def test_wcag_aa_contrast_across_idle_and_drag_curtain_states(self):
        # Canonical Admin tokens from PPDesignTokens.m
        l_surface = (1.0, 1.0, 1.0)
        l_primary_text = (0x2A / 255.0, 0x1D / 255.0, 0x21 / 255.0)
        l_secondary_text = (0x75 / 255.0, 0x66 / 255.0, 0x6B / 255.0)
        l_success = (0.204, 0.780, 0.349)
        l_info = (0.0, 0.478, 1.0)
        l_error = (1.0, 0.231, 0.188)

        # Light idle runway (~8% tint over white) & peak release curtain (~26% tint over white)
        for tint in (l_success, l_info, l_error):
            idle_bg = _blend(tint, l_surface, 0.08)
            peak_bg = _blend(tint, l_surface, 0.26)
            self.assertGreaterEqual(_contrast(l_primary_text, idle_bg), 4.5)
            self.assertGreaterEqual(_contrast(l_primary_text, peak_bg), 4.5)
            self.assertGreaterEqual(_contrast(l_secondary_text, idle_bg), 4.5)

        # Dark idle runway (~15% tint over #171214) & peak release curtain (~32% tint)
        d_surface = (0x17 / 255.0, 0x12 / 255.0, 0x14 / 255.0)
        d_primary_text = (0xFF / 255.0, 0xF8 / 255.0, 0xFA / 255.0)
        d_secondary_text = (0xA1 / 255.0, 0xA1 / 255.0, 0xAA / 255.0)
        d_success = (0.188, 0.820, 0.345)
        d_info = (0.039, 0.518, 1.0)
        d_error = (1.0, 0.271, 0.227)

        for tint in (d_success, d_info, d_error):
            idle_bg = _blend(tint, d_surface, 0.15)
            peak_bg = _blend(tint, d_surface, 0.32)
            self.assertGreaterEqual(_contrast(d_primary_text, idle_bg), 4.5)
            self.assertGreaterEqual(_contrast(d_primary_text, peak_bg), 4.5)
            self.assertGreaterEqual(_contrast(d_secondary_text, idle_bg), 4.5)


if __name__ == "__main__":
    unittest.main(verbosity=2)
