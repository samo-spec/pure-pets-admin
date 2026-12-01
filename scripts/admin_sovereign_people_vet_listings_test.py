from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]/"PurePetsAdmin"
class SovereignScreens(unittest.TestCase):
 def test_listing_header_in_flow(self):
  s=(ROOT/"Features/More/PPListingsCommandCenterView.swift").read_text().split("public struct PPListingsCommandCenterScreen")[1].split("public struct PPListingDetailDossierSheet")[0]
  self.assertNotIn("Spacer().frame(height: 72)",s)
  self.assertLess(s.index("sovereignNavigationBar"),s.index("ScrollView {"))
  self.assertIn("viewModel.approveListing(item)",s)
 def test_customer_permissions_have_labels_and_groups(self):
  s=(ROOT/"Features/Customers/UsersListView.swift").read_text()
  self.assertIn("sovereignCapabilityGroups",s)
  self.assertIn(".accessibilityLabel(item.title)",s)
  self.assertIn("viewModel.updateRestriction(customer:",s)
 def test_registration_preserves_disabled_verification(self):
  s=(ROOT/"Features/Customers/UsersListView.swift").read_text()
  self.assertIn("sovereignRegistrationHeading",s)
  self.assertIn("private var isVerified: Bool = false",s)
  self.assertIn("guard !isSubmitting else { return }",s)
 def test_vet_species_controls_are_siblings(self):
  s=(ROOT/"VeterinarianSection/PPVetEditorStudioScreen.swift").read_text()
  self.assertIn("private func sovereignSpeciesTile",s)
  self.assertIn("supportedKindIDs.sorted().first",s)
  self.assertIn("guard isFormValid, !isSaving else { return }",s)
  self.assertNotIn("vetToEdit!.copy() as!",s)
 def test_people_route_remains_authorized(self):
  s=(ROOT/"App/AdminAppShell.swift").read_text()
  p=s.split("private struct AdminPeopleDeckView")[1]
  self.assertIn("sovereignPeopleDirectorySurface",p)
  self.assertIn("if canUsers",p)
  self.assertIn("router.present(.users, session: session)",p)
if __name__=="__main__":unittest.main()
