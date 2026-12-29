#import "PPProviderFeatureAccessViewController.h"
#import "PPProviderService.h"
#import "PPProviderUI.h"
#import "PPStaffAuth.h"
#import "Language.h"
#import "PPAlertHelper.h"
#import "PPFunc+Haptics.h"
#import "PurePetsAdmin-Swift.h"

static NSString * const PPFeatureEntitlementCellID = @"PPFeatureEntitlementCellID";

#pragma mark - Typography Helpers

static inline UIFont *PPAppFontBold(CGFloat size) {
    return [UIFont fontWithName:@"Beiruti-Bold" size:size] ?: [UIFont boldSystemFontOfSize:size];
}


static inline UIFont *PPAppFontMedium(CGFloat size) {
    return [UIFont fontWithName:@"Beiruti-Medium" size:size] ?: [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
}

static inline UIFont *PPAppFontRegular(CGFloat size) {
    return [UIFont fontWithName:@"Beiruti-Regular" size:size] ?: [UIFont systemFontOfSize:size weight:UIFontWeightRegular];
}

static NSString *PPFeatureText(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSString *PPFeaturePlanName(NSDictionary *feature) {
    return PPProviderLocalizedText(feature[@"planName"], PPFeatureText(feature[@"planID"]));
}

static NSString *PPFeatureLimit(NSDictionary *feature) {
    NSString *value = [PPFeatureText(feature[@"limitValue"]) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([value isEqual:@"0"] || [value.lowercaseString isEqual:@"unlimited"]) return @"";
    return value;
}

static NSString *PPFeatureState(NSDictionary *feature) {
    BOOL enabled = ![feature[@"enabled"] isKindOfClass:NSNumber.class] || [feature[@"enabled"] boolValue];
    if (!enabled) return kLang(@"Providers_Status_Inactive");
    NSString *limit = PPFeatureLimit(feature);
    NSString *value = limit.length ? [NSString stringWithFormat:@"%@ · \u2068%@\u2069", kLang(@"Providers_Limit_Title"), limit] : kLang(@"unlimited_limit");
    return [NSString stringWithFormat:@"%@ · %@", kLang(@"Providers_Status_Active"), value];
}

static NSString *PPFeaturePlanState(NSDictionary *feature) {
    NSString *status = PPFeatureText(feature[@"planStatus"]).lowercaseString;
    if ([status isEqual:@"paused"]) return kLang(@"PartnerSub_Status_paused");
    if ([status isEqual:@"expired"]) return kLang(@"PartnerSub_Status_expired");
    if ([status isEqual:@"disabled"]) return kLang(@"Providers_Status_Inactive");
    if ([@[@"active", @"inactive", @"archived"] containsObject:status]) return PPProviderLocalizedStatus(status);
    return status.length ? status : kLang(@"Providers_NotAvailable");
}

static UILabel *PPFeatureLabel(NSString *text, UIFontTextStyle style, CGFloat size, BOOL strong) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:strong ? PPAppFontBold(size) : PPAppFontRegular(size)];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textColor = strong ? PPProviderPrimaryTextColor() : PPProviderSecondaryTextColor();
    label.textAlignment = Language.alignmentForCurrentLanguage;
    return label;
}

#pragma mark - Pushed Feature Detail View Controller

@interface PPFeatureDetailViewController : UIViewController
@property (nonatomic, strong) NSDictionary *feature;
@property (nonatomic, copy) NSArray<NSDictionary *> *records;
@property (nonatomic, strong) UIView *customNavBar;
@property (nonatomic, strong) UIButton *backButton;
@end

@implementation PPFeatureDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = kLang(@"Providers_Features_Detail_Title") ?: @"تفاصيل الصلاحية والميزة";
    self.view.backgroundColor = PPProviderCanvasColor();
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self pp_setupCustomNavBar];
    [self pp_setupUI];
}

- (void)pp_setupCustomNavBar {
    self.customNavBar = [UIView new];
    self.customNavBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.customNavBar.backgroundColor = PPProviderSurfaceColor();
    self.customNavBar.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self.view addSubview:self.customNavBar];

    UIView *navBorder = [UIView new];
    navBorder.translatesAutoresizingMaskIntoConstraints = NO;
    navBorder.backgroundColor = [[UIColor ppSurfaceBorder] colorWithAlphaComponent:0.6];
    [self.customNavBar addSubview:navBorder];

    UIView *navContentRow = [UIView new];
    navContentRow.translatesAutoresizingMaskIntoConstraints = NO;
    navContentRow.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self.customNavBar addSubview:navContentRow];

    self.backButton = [self pp_BackButtonWithSystemName:PPNavBackSymbolName() action:@selector(pp_handleBackAction)];
    self.backButton.accessibilityLabel = kLang(@"Back");
    [navContentRow addSubview:self.backButton];

    UIStackView *titleStack = [UIStackView new];
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;
    titleStack.axis = UILayoutConstraintAxisVertical;
    titleStack.alignment = UIStackViewAlignmentFill;
    titleStack.spacing = 1.0;
    [navContentRow addSubview:titleStack];

    UILabel *titleLabel = [UILabel new];
    titleLabel.font = PPAppFontBold(17.5);
    titleLabel.textColor = PPProviderPrimaryTextColor();
    titleLabel.text = kLang(@"Providers_Features_Detail_Title") ?: @"تفاصيل الصلاحية والميزة";
    titleLabel.textAlignment = [Language alignmentForCurrentLanguage];
    titleLabel.adjustsFontForContentSizeCategory = YES;
    [titleStack addArrangedSubview:titleLabel];

    NSString *featureKey = [self.feature[@"featureKey"] isKindOfClass:NSString.class] ? self.feature[@"featureKey"] : @"";
    UILabel *subLabel = [UILabel new];
    subLabel.font = PPAppFontRegular(11.5);
    subLabel.textColor = PPProviderSecondaryTextColor();
    subLabel.text = featureKey;
    subLabel.textAlignment = [Language alignmentForCurrentLanguage];
    subLabel.adjustsFontForContentSizeCategory = YES;
    [titleStack addArrangedSubview:subLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.customNavBar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.customNavBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.customNavBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.customNavBar.bottomAnchor constraintEqualToAnchor:navContentRow.bottomAnchor constant:10.0],

        [navContentRow.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:4.0],
        [navContentRow.leadingAnchor constraintEqualToAnchor:self.customNavBar.leadingAnchor constant:16.0],
        [navContentRow.trailingAnchor constraintEqualToAnchor:self.customNavBar.trailingAnchor constant:-16.0],
        [navContentRow.heightAnchor constraintEqualToConstant:44.0],

        [self.backButton.leadingAnchor constraintEqualToAnchor:navContentRow.leadingAnchor],
        [self.backButton.centerYAnchor constraintEqualToAnchor:navContentRow.centerYAnchor],
        [self.backButton.widthAnchor constraintEqualToConstant:44.0],
        [self.backButton.heightAnchor constraintEqualToConstant:44.0],

        [titleStack.leadingAnchor constraintEqualToAnchor:self.backButton.trailingAnchor constant:12.0],
        [titleStack.trailingAnchor constraintEqualToAnchor:navContentRow.trailingAnchor constant:-12.0],
        [titleStack.centerYAnchor constraintEqualToAnchor:navContentRow.centerYAnchor],

        [navBorder.leadingAnchor constraintEqualToAnchor:self.customNavBar.leadingAnchor],
        [navBorder.trailingAnchor constraintEqualToAnchor:self.customNavBar.trailingAnchor],
        [navBorder.bottomAnchor constraintEqualToAnchor:self.customNavBar.bottomAnchor],
        [navBorder.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
    ]];
}

- (void)pp_handleBackAction {
    [PPFunc pp_playSelectionEffect];
    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled()];
    } else {
        [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
    }
}

- (void)pp_copyFeatureKey {
    NSString *key = PPFeatureText(self.feature[@"featureKey"]);
    if (!key.length) return;
    UIPasteboard.generalPasteboard.string = key;
    [PPAlertHelper showSuccessIn:self title:kLang(@"Copied_To_Clipboard") subtitle:nil];
    [PPFunc pp_playSuccessEffect];
}

- (UIView *)pp_planBlock:(NSDictionary *)record primary:(BOOL)primary {
    UILabel *name = PPFeatureLabel(PPFeaturePlanName(record), primary ? UIFontTextStyleTitle2 : UIFontTextStyleHeadline, primary ? 23 : 17, YES);
    NSString *context = [NSString stringWithFormat:@"%@ · %@ · %@", PPProviderLocalizedType(record[@"providerType"]), kLang(@"Providers_Plan_Status"), PPFeaturePlanState(record)];
    UILabel *type = PPFeatureLabel(context, UIFontTextStyleSubheadline, 15, NO);
    UILabel *state = PPFeatureLabel(PPFeatureState(record), UIFontTextStyleSubheadline, 15, YES);
    UIStackView *block = [[UIStackView alloc] initWithArrangedSubviews:@[name, type, state]];
    block.axis = UILayoutConstraintAxisVertical;
    block.spacing = 5;
    block.isAccessibilityElement = YES;
    block.accessibilityLabel = name.text;
    block.accessibilityValue = [NSString stringWithFormat:@"%@, %@", context, state.text];
    if (primary) block.accessibilityTraits |= UIAccessibilityTraitHeader;
    return block;
}

- (void)pp_setupUI {
    UIScrollView *scrollView = [UIScrollView new];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.showsVerticalScrollIndicator = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self.view addSubview:scrollView];
    NSString *key = PPFeatureText(self.feature[@"featureKey"]);
    NSString *name = PPProviderLocalizedText(self.feature[@"title"], key);
    UILabel *heading = PPFeatureLabel(name, UIFontTextStyleTitle1, 28, YES);
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    UILabel *linked = PPFeatureLabel(kLang(@"Providers_Plan_Title"), UIFontTextStyleFootnote, 13, NO);
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[heading, linked, [self pp_planBlock:self.feature primary:YES]]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    [stack setCustomSpacing:5 afterView:linked];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:stack];

    // Use the complete loaded catalogue, independent of search and type filters.
    NSString *planID = PPFeatureText(self.feature[@"planID"]);
    NSMutableArray<NSDictionary *> *matches = [NSMutableArray array];
    for (NSDictionary *record in self.records) {
        NSString *otherID = PPFeatureText(record[@"planID"]);
        if (key.length && planID.length && otherID.length && ![otherID isEqualToString:planID] &&
            [PPFeatureText(record[@"featureKey"]) isEqualToString:key]) [matches addObject:record];
    }
    [matches sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [PPFeaturePlanName(a) localizedStandardCompare:PPFeaturePlanName(b)];
    }];
    if (matches.count) {
        UILabel *other = PPFeatureLabel(kLang(@"ProviderFile_OtherPlans"), UIFontTextStyleHeadline, 17, YES);
        other.accessibilityTraits |= UIAccessibilityTraitHeader;
        [stack addArrangedSubview:other];
        for (NSDictionary *record in matches) {
            UIView *line = [UIView new];
            line.backgroundColor = PPProviderSeparatorColor();
            [line.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale].active = YES;
            [stack addArrangedSubview:line];
            [stack addArrangedSubview:[self pp_planBlock:record primary:NO]];
        }
    }

    UILabel *keyTitle = PPFeatureLabel(kLang(@"Providers_FeatureKey_Title"), UIFontTextStyleFootnote, 13, NO);
    [stack addArrangedSubview:keyTitle];
    [stack setCustomSpacing:4 afterView:keyTitle];
    UILabel *value = PPFeatureLabel(key, UIFontTextStyleBody, 16, NO);
    value.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular]];
    UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
    copy.accessibilityLabel = kLang(@"Providers_Copy_Key");
    copy.enabled = key.length > 0;
    [copy setImage:[UIImage systemImageNamed:@"doc.on.doc"] forState:UIControlStateNormal];
    [copy addTarget:self action:@selector(pp_copyFeatureKey) forControlEvents:UIControlEventTouchUpInside];
    [copy.widthAnchor constraintEqualToConstant:44].active = YES;
    [copy.heightAnchor constraintEqualToConstant:44].active = YES;
    UIStackView *keyRow = [[UIStackView alloc] initWithArrangedSubviews:@[value, copy]];
    keyRow.alignment = UIStackViewAlignmentCenter;
    keyRow.spacing = 8;
    [stack addArrangedSubview:keyRow];

    UIButton *copyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    copyButton.enabled = key.length > 0;
    [copyButton setTitle:kLang(@"Providers_Copy_Key") forState:UIControlStateNormal];
    copyButton.titleLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleHeadline] scaledFontForFont:PPAppFontBold(17)];
    copyButton.titleLabel.numberOfLines = 0;
    copyButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    copyButton.tintColor = PPProviderBrandColor();
    [copyButton.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    [copyButton addTarget:self action:@selector(pp_copyFeatureKey) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:copyButton];
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.customNavBar.bottomAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor constant:PPScreenMargin],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor constant:-PPScreenMargin],
        [stack.widthAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.widthAnchor constant:-2 * PPScreenMargin]
    ]];
}

@end

#pragma mark - Feature and plan

@interface PPFeatureEntitlementCardCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *keyLabel;
@property (nonatomic, strong) UILabel *planLabel;
@property (nonatomic, strong) UILabel *stateLabel;
- (void)configureWithFeature:(NSDictionary *)feature;
@end

@implementation PPFeatureEntitlementCardCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = PPProviderSurfaceColor();
        self.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
        self.titleLabel = PPFeatureLabel(nil, UIFontTextStyleHeadline, 18, YES);
        self.planLabel = PPFeatureLabel(nil, UIFontTextStyleSubheadline, 15, NO);
        self.stateLabel = PPFeatureLabel(nil, UIFontTextStyleSubheadline, 15, NO);
        self.keyLabel = PPFeatureLabel(nil, UIFontTextStyleFootnote, 13, NO);
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.titleLabel, self.planLabel, self.stateLabel, self.keyLabel]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 4;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:15],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-15],
            [stack.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [stack.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor]
        ]];
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}
- (void)configureWithFeature:(NSDictionary *)feature {
    NSString *key = PPFeatureText(feature[@"featureKey"]);
    self.titleLabel.text = PPProviderLocalizedText(feature[@"title"], key);
    self.planLabel.text = [NSString stringWithFormat:@"\u2068%@\u2069 · %@", PPFeaturePlanName(feature), PPProviderLocalizedType(feature[@"providerType"])];
    self.stateLabel.text = PPFeatureState(feature);
    self.keyLabel.text = key;
    self.keyLabel.hidden = !key.length || [key isEqual:self.titleLabel.text];
    self.accessibilityLabel = self.titleLabel.text;
    self.accessibilityValue = [@[self.planLabel.text, self.stateLabel.text, self.keyLabel.hidden ? @"" : key] componentsJoinedByString:@", "];
}
@end

#pragma mark - Main View Controller

@interface PPProviderFeatureAccessViewController () <UISearchBarDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *allFeatures;
@property (nonatomic, strong) NSArray<NSDictionary *> *filteredFeatures;
@property (nonatomic, strong) NSArray<NSString *> *availableProviderTypes;
@property (nonatomic, copy, nullable) NSString *selectedProviderType;
@property (nonatomic, copy, nullable) NSString *searchQuery;

@property (nonatomic, strong) UIView *customNavBar;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) UILabel *navTitleLabel;
@property (nonatomic, strong) UILabel *navSubtitleLabel;
@property (nonatomic, strong) UIButton *refreshNavButton;
@property (nonatomic, strong) UIRefreshControl *refreshControl;

@property (nonatomic, strong) UIView *headerContainer;
@property (nonatomic, strong) UILabel *metricsLabel;

@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UIScrollView *chipsScrollView;
@property (nonatomic, strong) UIStackView *chipsStackView;
@property (nonatomic, strong) PPProviderStateView *stateView;
@property (nonatomic, strong) NSError *currentError;
@property (nonatomic, assign) BOOL isLoading;
@end

@implementation PPProviderFeatureAccessViewController

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.allFeatures = @[];
    self.filteredFeatures = @[];
    self.availableProviderTypes = @[];
    self.view.backgroundColor = PPProviderCanvasColor();
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self pp_evaluatePermissions];
    [self pp_setupCustomNavBar];
    [self pp_configureTableView];
    [self pp_buildHeader];
    [self loadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self pp_fitTableHeader];
}

#pragma mark - Setup

- (void)pp_evaluatePermissions {
    PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
    if (![staff hasAnyPermission:@[kStaffPermProvidersView, kStaffPermProvidersManage]]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self.navigationController popViewControllerAnimated:YES]; });
    }
}

- (void)pp_setupCustomNavBar {
    if (self.isEmbeddedInTab) {
        return;
    }
    self.customNavBar = [UIView new];
    self.customNavBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.customNavBar.backgroundColor = PPProviderSurfaceColor();
    self.customNavBar.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self.view addSubview:self.customNavBar];

    UIView *navBorder = [UIView new];
    navBorder.translatesAutoresizingMaskIntoConstraints = NO;
    navBorder.backgroundColor = [[UIColor ppSurfaceBorder] colorWithAlphaComponent:0.6];
    [self.customNavBar addSubview:navBorder];

    UIView *navContentRow = [UIView new];
    navContentRow.translatesAutoresizingMaskIntoConstraints = NO;
    navContentRow.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [self.customNavBar addSubview:navContentRow];

    self.backButton = [self pp_BackButtonWithSystemName:PPNavBackSymbolName() action:@selector(pp_handleBackAction)];
    [navContentRow addSubview:self.backButton];

    UIStackView *titleStack = [UIStackView new];
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;
    titleStack.axis = UILayoutConstraintAxisVertical;
    titleStack.alignment = UIStackViewAlignmentFill;
    titleStack.spacing = 1.0;
    [navContentRow addSubview:titleStack];

    self.navTitleLabel = [UILabel new];
    self.navTitleLabel.font = PPAppFontBold(17.5);
    self.navTitleLabel.textColor = PPProviderPrimaryTextColor();
    self.navTitleLabel.text = kLang(@"Providers_Features_Title");
    self.navTitleLabel.textAlignment = [Language alignmentForCurrentLanguage];
    self.navTitleLabel.adjustsFontForContentSizeCategory = YES;
    [titleStack addArrangedSubview:self.navTitleLabel];

    self.navTitleLabel.accessibilityTraits |= UIAccessibilityTraitHeader;

    self.refreshNavButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.refreshNavButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.refreshNavButton.accessibilityLabel = kLang(@"Refresh");
    self.refreshNavButton.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [[UIColor whiteColor] colorWithAlphaComponent:0.08]
            : [[UIColor blackColor] colorWithAlphaComponent:0.04];
    }];
    self.refreshNavButton.tintColor = PPProviderBrandColor();
    self.refreshNavButton.layer.cornerRadius = 18.0;
    UIImageSymbolConfiguration *refConf = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium];
    [self.refreshNavButton setImage:[UIImage systemImageNamed:@"arrow.clockwise" withConfiguration:refConf] forState:UIControlStateNormal];
    [self.refreshNavButton addTarget:self action:@selector(loadData) forControlEvents:UIControlEventTouchUpInside];
    [navContentRow addSubview:self.refreshNavButton];

    [NSLayoutConstraint activateConstraints:@[
        [self.customNavBar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.customNavBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.customNavBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.customNavBar.bottomAnchor constraintEqualToAnchor:navContentRow.bottomAnchor constant:10.0],

        [navContentRow.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:4.0],
        [navContentRow.leadingAnchor constraintEqualToAnchor:self.customNavBar.leadingAnchor constant:16.0],
        [navContentRow.trailingAnchor constraintEqualToAnchor:self.customNavBar.trailingAnchor constant:-16.0],
        [navContentRow.heightAnchor constraintEqualToConstant:44.0],

        [self.backButton.leadingAnchor constraintEqualToAnchor:navContentRow.leadingAnchor],
        [self.backButton.centerYAnchor constraintEqualToAnchor:navContentRow.centerYAnchor],
        [self.backButton.widthAnchor constraintEqualToConstant:44.0],
        [self.backButton.heightAnchor constraintEqualToConstant:44.0],

        [titleStack.leadingAnchor constraintEqualToAnchor:self.backButton.trailingAnchor constant:12.0],
        [titleStack.trailingAnchor constraintLessThanOrEqualToAnchor:self.refreshNavButton.leadingAnchor constant:-12.0],
        [titleStack.centerYAnchor constraintEqualToAnchor:navContentRow.centerYAnchor],

        [self.refreshNavButton.trailingAnchor constraintEqualToAnchor:navContentRow.trailingAnchor],
        [self.refreshNavButton.centerYAnchor constraintEqualToAnchor:navContentRow.centerYAnchor],
        [self.refreshNavButton.widthAnchor constraintEqualToConstant:44.0],
        [self.refreshNavButton.heightAnchor constraintEqualToConstant:44.0],

        [navBorder.leadingAnchor constraintEqualToAnchor:self.customNavBar.leadingAnchor],
        [navBorder.trailingAnchor constraintEqualToAnchor:self.customNavBar.trailingAnchor],
        [navBorder.bottomAnchor constraintEqualToAnchor:self.customNavBar.bottomAnchor],
        [navBorder.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
    ]];
}

- (void)pp_handleBackAction {
    [PPFunc pp_playSelectionEffect];
    if ([self respondsToSelector:@selector(pp_dismissWorkflowRouteIfPossible)]) {
        if ([self pp_dismissWorkflowRouteIfPossible]) {
            return;
        }
    }
    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)pp_configureTableView {
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = PPProviderCanvasColor();
    self.tableView.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 110.0;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.contentInset = UIEdgeInsetsMake(PPSpaceXS, 0.0, PPSpaceXXL, 0.0);
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:PPFeatureEntitlementCardCell.class forCellReuseIdentifier:PPFeatureEntitlementCellID];
    [self.view addSubview:self.tableView];

    UIRefreshControl *refresh = [UIRefreshControl new];
    refresh.tintColor = PPProviderBrandColor();
    [refresh addTarget:self action:@selector(loadData) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    self.tableView.refreshControl = refresh;

    self.stateView = [PPProviderStateView new];
    __weak typeof(self) weakSelf = self;
    self.stateView.retryHandler = ^{ [weakSelf loadData]; };
    self.tableView.backgroundView = self.stateView;

    NSLayoutYAxisAnchor *topTarget = (self.isEmbeddedInTab || !self.customNavBar)
        ? self.view.topAnchor
        : self.customNavBar.bottomAnchor;

    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:topTarget],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
    ]];
}

#pragma mark - Header Building

- (void)pp_buildHeader {
    UIView *container = [UIView new];
    container.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.metricsLabel = PPFeatureLabel(nil, UIFontTextStyleFootnote, 14, NO);
    _searchBar = [UISearchBar new];
    _searchBar.translatesAutoresizingMaskIntoConstraints = NO;
    _searchBar.searchBarStyle = UISearchBarStyleMinimal;
    _searchBar.placeholder = kLang(@"Providers_Features_Search_Placeholder") ?: @"بحث باسم الميزة، المفتاح، الخطة أو المزود...";
    _searchBar.delegate = self;
    _searchBar.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    _searchBar.searchTextField.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:PPAppFontMedium(17)];
    _searchBar.searchTextField.adjustsFontForContentSizeCategory = YES;
    _chipsScrollView = [UIScrollView new];
    _chipsScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _chipsScrollView.showsHorizontalScrollIndicator = NO;
    _chipsScrollView.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    _chipsStackView = [UIStackView new];
    _chipsStackView.translatesAutoresizingMaskIntoConstraints = NO;
    _chipsStackView.axis = UILayoutConstraintAxisHorizontal;
    _chipsStackView.spacing = 8.0;
    _chipsStackView.alignment = UIStackViewAlignmentCenter;
    _chipsStackView.distribution = UIStackViewDistributionFill;
    _chipsStackView.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [_chipsScrollView addSubview:_chipsStackView];

    [NSLayoutConstraint activateConstraints:@[
        [_searchBar.heightAnchor constraintGreaterThanOrEqualToConstant:48],
        [_chipsScrollView.heightAnchor constraintEqualToConstant:44.0],
        [_chipsStackView.topAnchor constraintEqualToAnchor:_chipsScrollView.contentLayoutGuide.topAnchor],
        [_chipsStackView.leadingAnchor constraintEqualToAnchor:_chipsScrollView.contentLayoutGuide.leadingAnchor],
        [_chipsStackView.trailingAnchor constraintEqualToAnchor:_chipsScrollView.contentLayoutGuide.trailingAnchor],
        [_chipsStackView.bottomAnchor constraintEqualToAnchor:_chipsScrollView.contentLayoutGuide.bottomAnchor],
        [_chipsStackView.heightAnchor constraintEqualToAnchor:_chipsScrollView.frameLayoutGuide.heightAnchor]
    ]];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_searchBar, _chipsScrollView, self.metricsLabel]];
    if (self.isEmbeddedInTab) {
        UILabel *heading = PPFeatureLabel(kLang(@"Providers_Features_Title"), UIFontTextStyleTitle2, 24, YES);
        heading.accessibilityTraits |= UIAccessibilityTraitHeader;
        [stack insertArrangedSubview:heading atIndex:0];
    }
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    [container addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:container.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:PPScreenMargin],
        [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-PPScreenMargin],
        [stack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-16]
    ]];
    self.headerContainer = container;
    self.tableView.tableHeaderView = container;
    [self pp_fitTableHeader];
}

- (void)pp_fitTableHeader {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (!self.headerContainer || width <= 0.0) return;
    self.headerContainer.frame = CGRectMake(0.0, 0.0, width, MAX(self.headerContainer.frame.size.height, 1.0));
    CGSize size = [self.headerContainer systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                                     withHorizontalFittingPriority:UILayoutPriorityRequired
                                           verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(self.headerContainer.frame.size.height - ceil(size.height)) > 0.5) {
        self.headerContainer.frame = CGRectMake(0.0, 0.0, width, ceil(size.height));
        self.tableView.tableHeaderView = self.headerContainer;
    }
}

#pragma mark - Chips Filter Setup

- (void)pp_rebuildChips {
    for (UIView *v in self.chipsStackView.arrangedSubviews) {
        [self.chipsStackView removeArrangedSubview:v];
        [v removeFromSuperview];
    }

    // "All" Chip
    [self pp_addChipWithTitle:(kLang(@"All") ?: @"الكل")
                        count:self.allFeatures.count
                   isSelected:(self.selectedProviderType == nil)
                   actionType:nil];

    // Provider Type Chips
    for (NSString *type in self.availableProviderTypes) {
        NSPredicate *pred = [NSPredicate predicateWithFormat:@"providerType ==[cd] %@", type];
        NSUInteger count = [self.allFeatures filteredArrayUsingPredicate:pred].count;
        BOOL selected = [self.selectedProviderType isEqualToString:type];
        NSString *localized = PPProviderLocalizedType(type);
        [self pp_addChipWithTitle:localized count:count isSelected:selected actionType:type];
    }
}

- (void)pp_addChipWithTitle:(NSString *)title count:(NSUInteger)count isSelected:(BOOL)isSelected actionType:(NSString *)type {
    UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    NSString *btnTitle = [NSString stringWithFormat:@" %@ (%lu) ", title, (unsigned long)count];
    [chip setTitle:btnTitle forState:UIControlStateNormal];
    UIFont *font = isSelected ? PPAppFontBold(15) : PPAppFontMedium(15);
    chip.titleLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline] scaledFontForFont:font maximumPointSize:22];
    chip.titleLabel.adjustsFontForContentSizeCategory = YES;
    chip.accessibilityTraits = UIAccessibilityTraitButton | (isSelected ? UIAccessibilityTraitSelected : 0);
    [chip setTitleColor:isSelected ? PPProviderBrandColor() : PPProviderSecondaryTextColor() forState:UIControlStateNormal];
    chip.backgroundColor = isSelected ? [PPProviderBrandColor() colorWithAlphaComponent:0.10] : UIColor.clearColor;
    PPApplyContinuousCorners(chip, 12.0);

    __weak typeof(self) weakSelf = self;
    [chip addAction:[UIAction actionWithHandler:^(UIAction * _Nonnull action) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.selectedProviderType = type;
        [self pp_rebuildChips];
        [self pp_applyFiltering];
        [self.tableView reloadData];
        [self pp_updateState];
        [self.tableView setContentOffset:CGPointZero animated:!UIAccessibilityIsReduceMotionEnabled()];
        [PPFunc pp_playSelectionEffect];
    }] forControlEvents:UIControlEventTouchUpInside];

    [self.chipsStackView addArrangedSubview:chip];
    [chip.heightAnchor constraintEqualToConstant:44.0].active = YES;
}

#pragma mark - Data Loading & Filtering

- (void)loadData {
    if (self.isLoading) return;
    self.isLoading = YES;
    self.currentError = nil;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.refreshNavButton.enabled = NO;
    [self pp_updateState];

    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] fetchPlansWithCompletion:^(NSArray<PPProviderPlan *> *plans, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.isLoading = NO;
            self.navigationItem.rightBarButtonItem.enabled = YES;
            self.refreshNavButton.enabled = YES;
            [self.refreshControl endRefreshing];
            self.currentError = error;
            if (!error) {
                self.allFeatures = [self pp_flattenFeaturesFromPlans:plans];
                [self pp_extractProviderTypes];
                [self pp_rebuildChips];
            }
            [self pp_refreshHeaderMetrics];
            [self pp_applyFiltering];
            [self pp_updateState];
            [self.tableView reloadData];
            if (error && self.allFeatures.count > 0) {
                [PPAlertHelper showAlertIn:self title:kLang(@"Providers_Features_LoadFailed") subtitle:kLang(@"Providers_Load_Error_Subtitle")];
            }
        });
    }];
}

- (void)pp_extractProviderTypes {
    NSMutableOrderedSet<NSString *> *types = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *feat in self.allFeatures) {
        NSString *type = [feat[@"providerType"] isKindOfClass:NSString.class] ? feat[@"providerType"] : @"";
        if (type.length > 0) [types addObject:type];
    }
    self.availableProviderTypes = types.array;
}

- (void)pp_applyFiltering {
    NSArray *result = self.allFeatures;

    // Filter by Provider Type
    if (self.selectedProviderType.length > 0) {
        NSPredicate *typePred = [NSPredicate predicateWithFormat:@"providerType ==[cd] %@", self.selectedProviderType];
        result = [result filteredArrayUsingPredicate:typePred];
    }

    // Filter by Search Query
    if (self.searchQuery.length > 0) {
        NSString *q = self.searchQuery;
        NSPredicate *searchPred = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *feat, NSDictionary<NSString *,id> *bindings) {
            NSString *key = feat[@"featureKey"] ?: @"";
            NSString *titleAr = feat[@"title"][@"ar"] ?: @"";
            NSString *titleEn = feat[@"title"][@"en"] ?: @"";
            NSString *planAr = feat[@"planName"][@"ar"] ?: @"";
            NSString *planEn = feat[@"planName"][@"en"] ?: @"";
            NSString *pType = feat[@"providerType"] ?: @"";
            return [key localizedCaseInsensitiveContainsString:q] ||
                   [titleAr localizedCaseInsensitiveContainsString:q] ||
                   [titleEn localizedCaseInsensitiveContainsString:q] ||
                   [planAr localizedCaseInsensitiveContainsString:q] ||
                   [planEn localizedCaseInsensitiveContainsString:q] ||
                   [pType localizedCaseInsensitiveContainsString:q];
        }];
        result = [result filteredArrayUsingPredicate:searchPred];
    }

    self.filteredFeatures = result;
}

- (NSArray<NSDictionary *> *)pp_flattenFeaturesFromPlans:(NSArray<PPProviderPlan *> *)plans {
    NSMutableArray<NSDictionary *> *features = [NSMutableArray array];
    for (PPProviderPlan *plan in plans) {
        for (NSDictionary *document in plan.featureDocuments) {
            if (![document isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *feature = [document mutableCopy];
            NSString *key = PPFeatureText(document[@"featureKey"]);
            if (!key.length) key = PPFeatureText(document[@"key"]);
            if (!key.length) key = PPFeatureText(document[@"id"]);
            if (!key.length) continue;
            feature[@"featureKey"] = key;
            if ([document[@"title"] isKindOfClass:NSString.class]) feature[@"title"] = @{@"en":document[@"title"], @"ar":document[@"title"]};
            else if (![document[@"title"] isKindOfClass:NSDictionary.class]) feature[@"title"] = @{};
            id limit = document[@"limitValue"];
            if (![limit isKindOfClass:NSNumber.class] && !PPFeatureText(limit).length) limit = document[@"limit"];
            feature[@"limitValue"] = [limit isKindOfClass:NSNumber.class] ? [limit stringValue] : PPFeatureText(limit);
            feature[@"planID"] = plan.planID ?: @"";
            feature[@"planName"] = plan.name ?: @{};
            feature[@"providerType"] = PPFeatureText(document[@"providerType"]).length ? document[@"providerType"] : (plan.providerType ?: @"");
            feature[@"planStatus"] = plan.status ?: @"";
            [features addObject:feature.copy];
        }
    }
    return features.copy;
}

- (void)pp_refreshHeaderMetrics {
    NSUInteger enabled = 0, limits = 0;
    for (NSDictionary *feature in self.allFeatures) {
        if (![feature[@"enabled"] isKindOfClass:NSNumber.class] || [feature[@"enabled"] boolValue]) enabled++;
        if (PPFeatureLimit(feature).length) limits++;
    }
    NSString *summary = [NSString stringWithFormat:kLang(@"Providers_Features_Summary_Format"), (unsigned long)self.allFeatures.count, (unsigned long)enabled, (unsigned long)self.availableProviderTypes.count];
    self.metricsLabel.text = [NSString stringWithFormat:@"%@ · %@ %lu", summary, kLang(@"limits_count_word"), (unsigned long)limits];
    self.metricsLabel.hidden = !self.allFeatures.count;
    [self pp_fitTableHeader];
}

- (void)pp_updateState {
    self.stateView.hidden = self.filteredFeatures.count > 0;
    if (self.filteredFeatures.count > 0) return;
    if (self.isLoading) {
        [self.stateView showLoadingWithTitle:kLang(@"Providers_Features_Loading") subtitle:kLang(@"Providers_Features_Subtitle")];
    } else if (self.currentError) {
        [self.stateView showErrorWithTitle:kLang(@"Providers_Features_LoadFailed") subtitle:kLang(@"Providers_Load_Error_Subtitle")];
    } else {
        [self.stateView showEmptyWithTitle:kLang(@"Providers_Features_Empty") subtitle:kLang(@"Providers_Features_Empty_Subtitle") symbol:@"shield.lefthalf.filled.badge.checkmark"];
    }
}

#pragma mark - Search Bar Delegate

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.searchQuery = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self pp_applyFiltering];
    [self pp_updateState];
    [self.tableView reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

#pragma mark - Table View DataSource & Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredFeatures.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PPFeatureEntitlementCardCell *cell = [tableView dequeueReusableCellWithIdentifier:PPFeatureEntitlementCellID forIndexPath:indexPath];
    NSDictionary *feature = self.filteredFeatures[(NSUInteger)indexPath.row];
    [cell configureWithFeature:feature];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:!UIAccessibilityIsReduceMotionEnabled()];
    if ((NSUInteger)indexPath.row >= self.filteredFeatures.count) return;
    [self.searchBar resignFirstResponder];
    NSDictionary *feature = self.filteredFeatures[(NSUInteger)indexPath.row];
    PPFeatureDetailViewController *detailVC = [PPFeatureDetailViewController new];
    detailVC.feature = feature;
    detailVC.records = self.allFeatures;
    [self.navigationController pushViewController:detailVC animated:!UIAccessibilityIsReduceMotionEnabled()];
    [PPFunc pp_playSelectionEffect];
}

@end
