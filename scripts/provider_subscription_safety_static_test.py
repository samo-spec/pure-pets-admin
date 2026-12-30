"""Source-only guards; native presentation and session behavior require device proof."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]/"PurePetsAdmin/Providers"
class SubscriptionSafety(unittest.TestCase):
    def test_authoritative_denial_clears_sensitive_dossier(self):
        s=(ROOT/"PPProviderSubscriptionsViewController.m").read_text()
        self.assertIn("PPSSubReadAccessDenied(error)",s)
        self.assertIn("- (void)clearUnauthorizedDossier",s)
        body=s.split("- (void)clearUnauthorizedDossier",1)[1].split("- (void)",1)[0]
        for field in ("self.partner = nil", "self.plans = @[]", "self.history = @[]", "self.subscriptionRequest = nil", "self.canManage = NO", "self.hasCurrentDossier = NO"):
            self.assertIn(field,body)
    def test_read_service_requires_matching_response_shape(self):
        s=(ROOT/"PPProviderService.m").read_text()
        self.assertIn("PPSubscriptionWorkspaceResponseMatchesQuery",s)
        self.assertIn("[partner[@\"profileId\"] isEqual:query[@\"profileId\"]]",s)
        self.assertIn("[response[@\"partners\"] isKindOfClass:NSArray.class]",s)
    def test_marketplace_receipt_verifies_owner_and_never_starts_billing(self):
        source=(ROOT.parent/"Features/Providers/ProvidersView.swift").read_text()
        handoff=source.split("private struct MarketplaceSubscriptionHandoff",1)[1].split("private struct ProviderReviewDecisionSheet",1)[0]
        for guard in ('profileID == application.userId + "_marketplace"', 'staff.uid == actorUID',
                      'staff.isActive()', 'staff.hasGlobalScope()', 'ticket == requestID',
                      'partner["profileId"] as? String == profileID',
                      'partner["userId"] as? String == application.userId',
                      'partner["providerType"] as? String == "marketplace"'):
            self.assertIn(guard,handoff)
        for field in ('partner["status"]', 'partner["operationalStatus"]', 'partner["subscriptionEligibility"]',
                      'PartnerReq_Status_pending', 'MarketReview_Unverified',
                      'PPSSubscriptionDetailWrapper(profileId: profileID, actorUid: actorUID)'):
            self.assertIn(field,handoff)
        self.assertEqual(handoff.count("PPProviderService.shared()."),1)
        self.assertIn('PPProviderService.shared().fetchSubscriptionWorkspace(["profileId": profileID])',handoff)
    def test_only_confirmed_marketplace_approval_opens_a_receipt(self):
        source=(ROOT.parent/"Features/Providers/ProvidersView.swift").read_text()
        for token in ('result?["applicationId"] as? String == appID', 'result?["decision"] as? String == decision',
                      'result?["partnerId"] as? String', 'completion(confirmed, confirmed ? approvedProfile : nil)',
                      'selectedDecision == "approved" && application.providerType == "marketplace"',
                      'guard approvingMarketplace else { dismiss(); return }',
                      'marketplaceReceipt = confirmedProfile ?? ""'):
            self.assertIn(token,source)
        self.assertIn('MarketplaceSubscriptionHandoff(application: application, profileID: marketplaceReceipt',source)
        self.assertIn('MarketplaceSubscriptionHandoff(application: application, profileID: resolvedProfileId',source)
if __name__ == "__main__": unittest.main()
