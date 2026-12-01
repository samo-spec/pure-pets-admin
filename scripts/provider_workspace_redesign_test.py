"""Source contract checks; not device or layout proof."""
import unittest
from pathlib import Path
root=Path(__file__).resolve().parents[1]/"PurePetsAdmin"
swift=(root/"Features/Providers/ProvidersView.swift").read_text()
plans=(root/"Providers/PPProviderPlansViewController.m").read_text()
class Workspace(unittest.TestCase):
    def test_localized_counts_use_format_arguments(self):
        for locale in ("ar","en"):
            s=(root/f"{locale}.lproj/Localizable.strings").read_text()
            for key in ("Providers_TotalApps_Format","Providers_Visible_Format"):
                line=next(l for l in s.splitlines() if l.startswith(f'"{key}"'))
                self.assertIn("%lld",line)
                self.assertNotIn("viewModel",line)
        self.assertIn('Int64(viewModel.filteredApps.count)',swift)
        self.assertIn('Int64(viewModel.applications.count)',swift)
    def test_embedded_create_is_permission_gated(self):
        s=plans.split("- (void)pp_buildTableHeader {",1)[1].split("- (UIView *)pp_createBentoTile",1)[0]
        self.assertIn("self.isEmbeddedInTab && self.canManage",s)
        self.assertIn("@selector(pp_presentNewPlanForm)",s)
    def test_real_owners_retained(self):
        for value in ("viewModel.fetch()", "onReviewAction()", "onCopyKey()", "PPProviderPlansViewController()"):
            self.assertIn(value,swift)
        for value in ("pp_applyFiltersAndReload", "pp_presentPlanDetailViewController", "PPProviderMoneyText(plan.costValue, plan.currency)", "kStaffPermProvidersManage"):
            self.assertIn(value,plans)
if __name__=="__main__": unittest.main()
