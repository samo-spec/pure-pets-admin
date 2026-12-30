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
    def test_provider_routes_keep_native_insets_at_both_router_levels(self):
        route = (root/"Shared/Routing/AdminRoute.swift").read_text()
        policy = route.split("var preservesProviderSafeArea: Bool",1)[1].split("var id: String",1)[0]
        for case in (".providerApplications", ".providerApplication", ".providerSubscription",
                     ".deliveryAccessRequest", ".providerPlans", ".providerFeatures", ".providerAccounting"):
            self.assertIn(case, policy)
        self.assertIn("return true", policy)
        self.assertIn("default:", policy)
        self.assertIn("return false", policy)
        app = (root/"App/AdminAppRoot.swift").read_text()
        shell = (root/"App/AdminAppShell.swift").read_text()
        self.assertIn("if router.presentedRoute?.preservesProviderSafeArea == true { return [] }",
                      app.split("private var rootIgnoredEdges:",1)[1].split("var body:",1)[0])
        self.assertIn("if route.preservesProviderSafeArea { return true }",
                      shell.split("private var routeDestination:",1)[1].split("private func tabLabel",1)[0])
        self.assertIn(".ignoresSafeArea(.all, edges: rootIgnoredEdges)", app)

    def test_shared_provider_workspace_reserves_native_bottom_inset(self):
        workspace = swift.split("private var workspace: some View",1)[1].split("private func workspaceHeader",1)[0]
        self.assertIn("providerTabContent(isRegular: isRegular)", workspace)
        self.assertIn(".frame(maxWidth: .infinity, maxHeight: .infinity)", workspace)
        self.assertIn(".safeAreaInset(edge: .bottom, spacing: 0)", workspace)
        self.assertIn("if !isRegular", workspace)
        self.assertIn("providerTabPicker", workspace)
        self.assertIn(".fixedSize(horizontal: false, vertical: true)", workspace)
        self.assertIn(".background(AdminSurface.surface, ignoresSafeAreaEdges: .bottom)", workspace)
        self.assertEqual(workspace.count(".ignoresSafeArea("),1)
        self.assertIn("AdminSurface.background.ignoresSafeArea()", workspace)
        self.assertNotIn("PPStatusBarHelper.statusBarHeight", workspace)
        for tab in (".subscriptions", ".applications", ".plans", ".features", ".accounting"):
            self.assertIn("case "+tab+":", swift.split("private func providerTabContent",1)[1].split("// MARK:",1)[0])

    def test_accounting_cannot_cancel_parent_or_keyboard_safe_area(self):
        accounting = (root/"Features/Providers/AdminProviderAccountingView.swift").read_text()
        content = accounting.split("public struct AdminProviderAccountingView: View",1)[1].split(".privacySensitive()",1)[0]
        self.assertEqual(content.count(".ignoresSafeArea("),1)
        self.assertIn("AdminSurface.background.ignoresSafeArea()", content)
        self.assertIn("customTopSpacing: 0", accounting)
        self.assertIn("UIHostingController(rootView: accountingView)", accounting)
        self.assertNotIn("accountingView.ignoresSafeArea(", accounting)
        self.assertIn("AdminProviderAccountingView(isEmbeddedInTab: true)", swift)

    def test_legacy_provider_viewports_use_safe_area_without_fixed_dock_padding(self):
        features=swift.split("public struct AdminProviderFeaturesView: View",1)[1].split("private var catalogOverview",1)[0]
        self.assertIn(".refreshable",features)
        self.assertIn("AdminFeatureInspectorSheet",features)
        self.assertNotIn(".ignoresSafeArea(", features)
        self.assertIn('staff.hasPermission("providers.view") || staff.hasPermission("providers.manage")',swift)
        subscriptions = (root/"Providers/PPProviderSubscriptionsViewController.m").read_text()
        for source in (plans, subscriptions):
            self.assertIn("[self.tableView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor]", source)
            self.assertNotIn("[self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]", source)
        self.assertIn("[scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor]", plans)
        self.assertNotIn("UIEdgeInsetsMake(6.0, 0.0, 110.0, 0.0)",plans)
if __name__=="__main__": unittest.main()
