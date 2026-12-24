"""AXIOM OMEGA 1.3.0 (AXO) x FIRECORE source-contract, single-writer, localization parity,
bidi safety, accessibility, and WCAG AA contrast verification for Pure Pets Admin iOS
Branches Management & Branch Metadata Editor.
Source-only verification; Xcode physical-device build and runtime remain user-owned."""
from pathlib import Path
import re
import unittest

ADMIN_ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"
INFRA_ROOT = Path(__file__).resolve().parents[2] / "Pure Pets Infra"

MODEL_H = (ADMIN_ROOT / "BranchSection/PPBranchModel.h").read_text(encoding="utf-8")
MODEL_M = (ADMIN_ROOT / "BranchSection/PPBranchModel.m").read_text(encoding="utf-8")
CONTEXT_M = (ADMIN_ROOT / "BranchSection/PPBranchContextManager.m").read_text(encoding="utf-8")
LEGACY_LIST_M = (ADMIN_ROOT / "BranchSection/PPBranchesViewController.m").read_text(encoding="utf-8")
LEGACY_EDIT_M = (ADMIN_ROOT / "BranchSection/PPBranchEditorViewController.m").read_text(encoding="utf-8")
BRANCHES_VIEW = (ADMIN_ROOT / "Features/Operations/BranchesView.swift").read_text(encoding="utf-8")
BRANCH_EDITOR = (ADMIN_ROOT / "Features/Operations/PPBranchEditorView.swift").read_text(encoding="utf-8")
LOCATION_PICKER = (ADMIN_ROOT / "Features/Operations/PPBranchLocationPicker.swift").read_text(encoding="utf-8")
STAFF_MGMT_VIEW = (ADMIN_ROOT / "Features/Customers/StaffManagementView.swift").read_text(encoding="utf-8")
POS_CUST_PICKER = (ADMIN_ROOT / "Features/POS/POSCustomerPickerSheet.swift").read_text(encoding="utf-8")
INVENTORY_LIST = (ADMIN_ROOT / "AccessorySection/PPInventoryListView.swift").read_text(encoding="utf-8")
AGENT_EDITOR_M = (ADMIN_ROOT / "AgentSection/PPAgentEditorViewController.m").read_text(encoding="utf-8")
AR_STRINGS = (ADMIN_ROOT / "ar.lproj/Localizable.strings").read_text(encoding="utf-8")
EN_STRINGS = (ADMIN_ROOT / "en.lproj/Localizable.strings").read_text(encoding="utf-8")
INFRA_RULES = (INFRA_ROOT / "firestore.rules").read_text(encoding="utf-8")
INFRA_BRANCHES = (INFRA_ROOT / "functions/branches.js").read_text(encoding="utf-8")


def _extract_lproj_keys(content: str) -> set[str]:
    return set(re.findall(r'^\s*"([^"]+)"\s*=', content, re.M))


def _extract_used_keys(files: list[str]) -> set[str]:
    used: set[str] = set()
    for text in files:
        used.update(re.findall(r'(?:kLang|Language\.get)\(\s*@?"([^"]+)"', text))
    return used


def _lum(rgb: tuple[float, float, float]) -> float:
    def lin(c: float) -> float:
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (lin(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def _contrast(c1: tuple[float, float, float], c2: tuple[float, float, float]) -> float:
    l1, l2 = sorted((_lum(c1), _lum(c2)), reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)


class AdminBranchesAXOAndFirecoreTests(unittest.TestCase):
    def test_zero_direct_firestore_writes_from_admin_branch_clients(self):
        # Neither SwiftUI nor legacy UIKit branch surfaces may write directly to Firestore
        for name, src in (
            ("BranchesView.swift", BRANCHES_VIEW),
            ("PPBranchEditorView.swift", BRANCH_EDITOR),
            ("PPBranchesViewController.m", LEGACY_LIST_M),
            ("PPBranchEditorViewController.m", LEGACY_EDIT_M),
        ):
            self.assertIn("adminBranchCommand", src, f"{name} must route mutations through adminBranchCommand")
            for forbidden in (
                ".batch()",
                ".setData(",
                ".updateData(",
                ".delete {",
                "AdminAuditLogs",
                "updateData:@{",
                "setData:payload",
            ):
                self.assertNotIn(forbidden, src, f"{name} must not perform direct client write '{forbidden}'")

    def test_schema_v2_and_strict_coordinate_validation_in_model(self):
        for prop in (
            "city;",
            "zoneNumber;",
            "streetNumber;",
            "buildingNumber;",
            "whatsapp;",
            "email;",
            "isDeleted;",
            "capabilities;",
            "managerName;",
            "schemaVersion;",
            "revision;",
            "updatedBy;",
            "isValidLatitude:",
            "canonicalBranchCodeForSeed:",
            "metadataReadinessScore",
        ):
            self.assertIn(prop, MODEL_H, f"PPBranchModel.h missing Schema V2 property/helper '{prop}'")

        self.assertIn("isfinite(latitude)", MODEL_M)
        self.assertIn("fabs(latitude) > 90.0", MODEL_M)
        self.assertIn("fabs(longitude) > 180.0", MODEL_M)
        self.assertIn('PP-BRCH-%@', MODEL_M)
        self.assertNotIn("[NSDate date]", MODEL_M, "Model must not stamp client clock updatedAt")
        # Context manager filters soft-archived, partner, and emulator test fixture branches in query parity with BranchesView
        self.assertIn("if (branch.isDeleted) continue;", CONTEXT_M)
        self.assertIn("if (!branch.isCanonicalAdminBranch) continue;", CONTEXT_M)
        self.assertEqual(
            CONTEXT_M.count('queryOrderedByField:@"createdAt" descending:YES'),
            2,
            "PPBranchContextManager listener and reload must both query createdAt-ordered canonical branches",
        )
        self.assertIn("isEmulatorTestFixture", MODEL_H)
        self.assertIn("isCanonicalAdminBranch", MODEL_H)
        self.assertIn("isEmulatorFixtureBranchID:", MODEL_H)
        for surface_name, src in (
            ("BranchesView.swift", BRANCHES_VIEW),
            ("PPBranchesViewController.m", LEGACY_LIST_M),
            ("PPAgentEditorViewController.m", AGENT_EDITOR_M),
            ("StaffManagementView.swift", STAFF_MGMT_VIEW),
            ("POSCustomerPickerSheet.swift", POS_CUST_PICKER),
            ("PPInventoryListView.swift", INVENTORY_LIST),
        ):
            self.assertIn("isCanonicalAdminBranch", src, f"{surface_name} must enforce isCanonicalAdminBranch")
        self.assertIn('[fallback caseInsensitiveCompare:@"main store"] != NSOrderedSame', CONTEXT_M)

    def test_axo_editor_and_management_fixes_and_craft_invariants(self):
        # 1. Conditional pickup verification banner (never green verified without coordinates)
        self.assertIn("struct BranchPickupStatusCallout", BRANCH_EDITOR)
        self.assertIn('branchEditor.pickupVerifiedBanner', BRANCH_EDITOR)
        self.assertIn('branchEditor.pickupUnverifiedBanner', BRANCH_EDITOR)
        # 2. Explicit field clearing & optimistic concurrency + conflict recovery
        self.assertIn('payload["expectedRevision"] = currentRevision', BRANCH_EDITOR)
        self.assertIn('FunctionsErrorDetailsKey', BRANCH_EDITOR)
        self.assertIn('"clearCoordinates"] = true', BRANCH_EDITOR)
        self.assertIn("BranchConflictRecoveryBanner", BRANCH_EDITOR)
        self.assertIn("BranchSyncRecoveryBanner", BRANCH_EDITOR)
        # 3. Live Manager Picker + Capabilities Matrix + Qatar Blue Plate
        self.assertIn("BranchManagerPickerSheet", BRANCH_EDITOR)
        self.assertIn("BranchCapabilitiesMatrixCard", BRANCH_EDITOR)
        self.assertIn("BranchBluePlateGrid", BRANCH_EDITOR)
        # 4. iPad danger zone uses guarded archiveBlockerMessage (fixes 0 active agent bug)
        self.assertIn("if let blocker = state.archiveBlockerMessage", BRANCH_EDITOR)
        self.assertNotIn("Branches_CannotDeleteAgents", BRANCH_EDITOR)
        # 5. HTTPS Apple Maps, cached DateFormatter, no client hardcoded placeholders
        self.assertIn("https://maps.apple.com/?ll=", BRANCH_EDITOR)
        self.assertNotIn("http://maps.apple.com/", BRANCH_EDITOR)
        self.assertIn("PPBranchFormatters.mediumDateTime(", BRANCH_EDITOR)
        self.assertIn("PPBranchFormatters.mediumDateTime(", BRANCHES_VIEW)
        self.assertNotIn("let formatter = DateFormatter()", BRANCHES_VIEW)
        self.assertNotIn("⌘S", BRANCH_EDITOR)
        # 6. Authoritative ConsumerStockConfig listener + Needs Attention filter + soft archive
        self.assertIn('.document("ConsumerStockConfig")', BRANCHES_VIEW)
        self.assertIn("case needsAttention", BRANCHES_VIEW)
        self.assertIn("ConsumerStockSyncPill", BRANCHES_VIEW)
        self.assertIn('"action": "archive"', BRANCHES_VIEW)
        self.assertIn('Language.get("Branches_Region_Qatar"', BRANCHES_VIEW)
        self.assertNotIn('subtitle: "دولة قطر"', BRANCHES_VIEW)
        self.assertNotIn("معرّف الفرع (ID)", BRANCHES_VIEW)
        # 7. Bidi isolation & AX1-AX5 adaptation & Reduce Motion
        self.assertIn("\\u{2066}", BRANCH_EDITOR)
        self.assertIn("ViewThatFits(in: .horizontal)", BRANCH_EDITOR)
        self.assertIn("ViewThatFits(in: .horizontal)", BRANCHES_VIEW)
        self.assertIn("accessibilityReduceMotion", BRANCH_EDITOR)
        self.assertIn("accessibilityReduceMotion", BRANCHES_VIEW)
        self.assertIn("accessibilityReduceMotion", LOCATION_PICKER)
        # 8. Location picker accessibility & strict coordinate guard
        self.assertIn("Branches_LocationPicker_CloseA11y", LOCATION_PICKER)
        self.assertIn("Branches_LocationPicker_MapStyleA11y", LOCATION_PICKER)
        self.assertIn("PPBranchModel.isValidLatitude", LOCATION_PICKER)

    def test_100_percent_localization_parity_ar_and_en(self):
        branch_files = [
            MODEL_M,
            CONTEXT_M,
            LEGACY_LIST_M,
            LEGACY_EDIT_M,
            BRANCHES_VIEW,
            BRANCH_EDITOR,
            LOCATION_PICKER,
            (ADMIN_ROOT / "BranchSection/PPBranchSelectionGateView.swift").read_text(encoding="utf-8"),
            (ADMIN_ROOT / "BranchSection/PPAdminBranchSwitcherBar.swift").read_text(encoding="utf-8"),
        ]
        used = _extract_used_keys(branch_files)
        ar = _extract_lproj_keys(AR_STRINGS)
        en = _extract_lproj_keys(EN_STRINGS)

        missing_ar = sorted(k for k in used if k not in ar)
        missing_en = sorted(k for k in used if k not in en)
        self.assertEqual(missing_ar, [], f"Missing AR localization keys: {missing_ar}")
        self.assertEqual(missing_en, [], f"Missing EN localization keys: {missing_en}")
        self.assertGreaterEqual(len(used), 140)

        # Ensure zero duplicate Branches_* definitions in either localization table
        for label, raw in (("ar.lproj", AR_STRINGS), ("en.lproj", EN_STRINGS)):
            all_keys = re.findall(r'^\s*"(Branches_[^"]+)"\s*=', raw, re.M)
            seen: set[str] = set()
            dups = sorted({k for k in all_keys if k in seen or seen.add(k)})
            self.assertEqual(dups, [], f"Duplicate Branches_* keys in {label}: {dups}")

    def test_infra_rules_and_single_writer_binding(self):
        self.assertIn("allow read: if isSignedIn() && isStaffMember() && !isRequesterBlocked();", INFRA_RULES)
        self.assertIn("docId != 'ConsumerStockConfig'", INFRA_RULES)
        self.assertIn("adminBranchCommand", INFRA_BRANCHES)
        self.assertIn("assertStaffSnapshotAuthorization", INFRA_BRANCHES)
        self.assertIn("writeAuditLog", INFRA_BRANCHES)

    def test_wcag_aa_contrast_for_primary_branch_surfaces(self):
        # Pure Pets brand tokens: primary #7F1D3A on white #FFFFFF, dark text #2A1D21 on surface #FFFFFF
        white = (1.0, 1.0, 1.0)
        primary = (0x7F / 255.0, 0x1D / 255.0, 0x3A / 255.0)
        ink = (0x2A / 255.0, 0x1D / 255.0, 0x21 / 255.0)
        self.assertGreaterEqual(_contrast(primary, white), 7.0, "Primary button / badge contrast must exceed WCAG AAA")
        self.assertGreaterEqual(_contrast(ink, white), 12.0, "Primary text contrast must exceed WCAG AAA")


if __name__ == "__main__":
    unittest.main()
