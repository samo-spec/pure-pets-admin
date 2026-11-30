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
if __name__ == "__main__": unittest.main()
