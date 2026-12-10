from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "PurePetsAdmin"
VIEW = (APP / "Features/POS/POSFastSellView.swift").read_text()
BRIDGE = (APP / "BranchSection/PPBranchContextBridge.swift").read_text()
MANAGER_H = (APP / "BranchSection/PPBranchContextManager.h").read_text()
MANAGER_M = (APP / "BranchSection/PPBranchContextManager.m").read_text()
EN = (APP / "en.lproj/Localizable.strings").read_text()
AR = (APP / "ar.lproj/Localizable.strings").read_text()
INBOX = VIEW.split("// MARK: - Customer Wholesale Request Inbox", 1)[1]


class WholesaleInboxContractTests(unittest.TestCase):
    def test_branch_loading_uses_shared_firestore_context_not_missing_callable(self):
        self.assertIn("branchContext.reload { loadedBranches, error in", INBOX)
        self.assertIn("reloadAvailableBranchesWithResult", BRIDGE)
        self.assertIn("reloadAvailableBranchesWithResult", MANAGER_H)
        self.assertIn("if (error || !snapshot", MANAGER_M)
        self.assertNotIn('call("listWholesaleStaffBranches")', INBOX)

    def test_requests_and_reviews_remain_server_callable_only(self):
        self.assertIn('call("listWholesaleStaffRequests"', INBOX)
        self.assertIn('call("reviewWholesaleStaffRequest"', INBOX)
        self.assertIn('"branchId": requestedBranchID', INBOX)
        self.assertIn('"branchId": review.branchID', INBOX)
        self.assertNotIn('collection("Orders")', INBOX)
        self.assertNotIn('collection("Orders").document', INBOX)

    def test_loading_error_empty_and_retry_states_are_distinct(self):
        for token in ("isLoadingBranches", "isLoadingRequests", "branchError", "requestError", "reviewError"):
            self.assertIn(token, INBOX)
        self.assertIn("POS_WholesaleRetry", INBOX)
        self.assertIn("POS_WholesaleNoRequestsTitle", INBOX)
        self.assertIn("POS_WholesaleLoadingRequests", INBOX)

    def test_review_is_branch_bound_and_does_not_trigger_checkout(self):
        self.assertIn("let branchID: String", INBOX)
        self.assertIn("ReviewDecision(request: request, branchID: branchID", INBOX)
        self.assertIn("POS_WholesaleDecisionConfirmMessage", INBOX)
        self.assertIn("This only changes the request status", EN)

    def test_design_contract_is_bilingual_accessible_and_rtl_safe(self):
        self.assertIn("Language.isRTL()", INBOX)
        self.assertIn("AdminSurface.primary", INBOX)
        self.assertIn("AdminSurface.hairline", INBOX)
        self.assertIn("accessibilityIdentifier(\"admin.pos.wholesale.search\")", INBOX)
        self.assertIn("accessibilityIdentifier(\"admin.pos.wholesale.branch\")", INBOX)
        required = (
            "POS_WholesaleInboxTitle",
            "POS_WholesaleInboxSubtitle",
            "POS_WholesalePending",
            "POS_WholesaleAccepted",
            "POS_WholesaleSearchPlaceholder",
            "POS_WholesaleNoRequestsTitle",
            "POS_WholesaleBranchLoadFailed",
        )
        for key in required:
            self.assertIn(f'"{key}"', EN)
            self.assertIn(f'"{key}"', AR)


if __name__ == "__main__":
    unittest.main()
