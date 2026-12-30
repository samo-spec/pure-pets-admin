#import "PPProviderPlansViewController.h"
#import "PPProviderService.h"
#import "PPProviderUI.h"
#import "PPStaffAuth.h"
#import "PPFirebaseCompat.h"
#import <math.h>
#import "Language.h"
#import "PPAlertHelper.h"
#import "PPFunc+Haptics.h"
#import "PurePetsAdmin-Swift.h"

// MARK: - Helper Functions & Sector Utilities

static NSString * const PPPlanCellIdentifier = @"PPProviderPlanCardCell";
static const NSUInteger PPPlanLimitPerProviderType = 5;

// Shared typography and terms keep the same reading order in the list, detail and review.
static UILabel *PPPlanLabel(NSString *text, UIFontTextStyle style, CGFloat size, BOOL bold) {
    UILabel *label = [UILabel new];
    UIFont *base = [UIFont fontWithName:bold ? @"Beiruti-Bold" : @"Beiruti-Medium" size:size]
        ?: [UIFont systemFontOfSize:size weight:bold ? UIFontWeightBold : UIFontWeightMedium];
    label.font = [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:base];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = bold ? PPProviderPrimaryTextColor() : PPProviderSecondaryTextColor();
    label.textAlignment = [Language alignmentForCurrentLanguage];
    label.numberOfLines = 0;
    label.text = text;
    return label;
}

static BOOL PPPlanHasPricing(PPProviderPlan *plan) {
    return plan.currency.length && isfinite(plan.costValue) && isfinite(plan.commissionRate);
}

static NSString *PPPlanPercent(double value) {
    if (!isfinite(value)) return kLang(@"Providers_NotAvailable");
    return [NSString stringWithFormat:@"%@%%", @(value).stringValue];
}

static NSString *PPPlanFee(PPProviderPlan *plan) {
    if (!isfinite(plan.costValue) || !plan.currency.length) return kLang(@"Providers_NotAvailable");
    return [plan.costType isEqualToString:@"percentage"] ? PPPlanPercent(plan.costValue)
        : PPProviderMoneyText(plan.costValue, plan.currency);
}

static NSString *PPPlanCaption(PPProviderPlan *plan) {
    NSString *type = PPProviderLocalizedType(plan.providerType);
    NSString *status = PPProviderLocalizedStatus(plan.status);
    return [(plan.isRecommended ? @[type, status, kLang(@"Providers_Plans_Recommended")] : @[type, status])
        componentsJoinedByString:@" · "];
}

static NSString *PPPlanSubscribers(NSNumber *count) {
    return count ? [NSString stringWithFormat:@"%@ · %@", kLang(@"Fin_Subscribers"), count] : kLang(@"Fin_NoCount");
}

static BOOL PPPlanHasFeatures(PPProviderPlan *plan) {
    return plan.featureDocumentsLoaded && plan.featureDocuments.count >= plan.features.count;
}

static NSString *PPPlanBenefitSummary(PPProviderPlan *plan) {
    if (!PPPlanHasFeatures(plan)) return kLang(@"Providers_NotAvailable");
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSDictionary *item in plan.featureDocuments) {
        NSString *key = PPSafeString(item[@"featureKey"]);
        NSString *name = PPProviderLocalizedText(item[@"title"], key.length ? key : PPSafeString(item[@"featureId"]));
        BOOL enabled = ![item[@"enabled"] isKindOfClass:NSNumber.class] || [item[@"enabled"] boolValue];
        NSString *limit = PPSafeString(item[@"limitValue"]);
        if (limit.length) name = [NSString stringWithFormat:@"%@ · %@", name, limit];
        if (!enabled) name = [NSString stringWithFormat:@"%@ · %@", name, kLang(@"Disabled")];
        [names addObject:name];
    }
    return names.count ? [names componentsJoinedByString:@"\n"] : kLang(@"Providers_Plans_No_Features");
}

static UIButton *PPPlanPrimary(NSString *title) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = PPPlanLabel(@"", UIFontTextStyleHeadline, 19, YES).font;
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.backgroundColor = PPProviderBrandColor();
    button.layer.cornerRadius = 15;
    button.contentEdgeInsets = UIEdgeInsetsMake(12, 18, 12, 18);
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    return button;
}

// This read-only surface never owns a payload or issues a service call.
@interface PPProviderPlanDetailViewController : UIViewController
@property (nonatomic, strong) UIStackView *rows;
@end

@implementation PPProviderPlanDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = PPProviderCanvasColor();
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    self.rows = [UIStackView new];
    self.rows.axis = UILayoutConstraintAxisVertical;
    self.rows.spacing = 14;
    self.rows.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:self.rows];
    UILayoutGuide *content = scroll.contentLayoutGuide;
    UILayoutGuide *frame = scroll.frameLayoutGuide;
    NSLayoutConstraint *width = [self.rows.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-40];
    width.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [content.widthAnchor constraintEqualToAnchor:frame.widthAnchor],
        [self.rows.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [self.rows.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [self.rows.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [self.rows.widthAnchor constraintLessThanOrEqualToAnchor:frame.widthAnchor constant:-40],
        [self.rows.widthAnchor constraintLessThanOrEqualToConstant:600], width
    ]];
}

- (void)showIdentity:(NSString *)name context:(NSString *)context {
    [self loadViewIfNeeded];
    UILabel *heading = PPPlanLabel(name, UIFontTextStyleTitle1, 29, YES);
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    [self.rows addArrangedSubview:heading];
    [self.rows setCustomSpacing:2 afterView:heading];
    [self.rows addArrangedSubview:PPPlanLabel(context, UIFontTextStyleSubheadline, 16, NO)];
}

- (void)addTerm:(NSString *)title value:(NSString *)value previous:(NSString *)previous {
    if (!value.length) return;
    BOOL changed = previous && ![previous isEqualToString:value];
    UILabel *caption = PPPlanLabel(title, UIFontTextStyleFootnote, 15, NO);
    UIStackView *term = [[UIStackView alloc] initWithArrangedSubviews:@[caption]];
    term.axis = UILayoutConstraintAxisVertical;
    term.spacing = 3;
    NSString *result = value;
    if (changed) {
        NSString *before = [NSString stringWithFormat:@"%@ · %@", kLang(@"Audit_Before"), previous.length ? previous : kLang(@"Providers_NotAvailable")];
        [term addArrangedSubview:PPPlanLabel(before, UIFontTextStyleBody, 18, NO)];
        result = [NSString stringWithFormat:@"%@ · %@", kLang(@"Audit_After"), value];
    }
    UILabel *after = PPPlanLabel(result, UIFontTextStyleBody, 19, YES);
    [term addArrangedSubview:after];
    term.isAccessibilityElement = YES;
    term.accessibilityLabel = title;
    term.accessibilityValue = changed ? [NSString stringWithFormat:@"%@, %@", [(UILabel *)term.arrangedSubviews[1] text], result] : value;
    [self.rows addArrangedSubview:term];
}

- (void)close {
    [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
@end

static BOOL PPPlanMayManage(void) {
    PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
    return staff.isActive && staff.hasGlobalScope && [staff.uid isEqualToString:[FIRAuth auth].currentUser.uid]
        && [staff hasPermission:kStaffPermProvidersManage];
}

// Decimal keyboards can emit Eastern Arabic or Persian digits. Reject an empty or
// partial amount rather than letting doubleValue silently turn it into a free plan.
static double PPPlanAmount(NSString *text) {
    NSMutableString *value = [[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] mutableCopy];
    if (value.length == 0) return NAN;
    for (NSUInteger i = 0; i < value.length; ++i) {
        unichar c = [value characterAtIndex:i];
        if (c == 0x066B) [value replaceCharactersInRange:NSMakeRange(i, 1) withString:@"."];
        else if ((c >= 0x0660 && c <= 0x0669) || (c >= 0x06F0 && c <= 0x06F9)) {
            [value replaceCharactersInRange:NSMakeRange(i, 1) withString:[NSString stringWithFormat:@"%d", (int)(c & 0x0F)]];
        }
    }
    if ([value rangeOfString:@"^[0-9]+(\\.[0-9]+)?$" options:NSRegularExpressionSearch].location == NSNotFound) return NAN;
    return value.doubleValue;
}

// MARK: - AION Plan Editing Studio (presentation only)
@interface PPProviderPlanEditViewController : UIViewController <UITextFieldDelegate>
@property (nonatomic, copy) NSString *providerType;
@property (nonatomic, strong, nullable) PPProviderPlan *existingPlan;
@property (nonatomic, copy) void (^onSave)(NSString *, NSString *, double, double, NSString *);
@property (nonatomic, copy) NSString *billingInterval;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UITextField *englishField;
@property (nonatomic, strong) UITextField *arabicField;
@property (nonatomic, strong) UITextField *priceField;
@property (nonatomic, strong) UITextField *commissionField;
@property (nonatomic, strong) UIButton *saveButton;
@property (nonatomic, assign) BOOL committing;
@end

@implementation PPProviderPlanEditViewController

- (UILabel *)studioLabel:(NSString *)text size:(CGFloat)size bold:(BOOL)bold style:(UIFontTextStyle)style {
    return PPPlanLabel(text, style, size, bold);
}

- (UITextField *)studioField:(NSString *)label value:(NSString *)value keyboard:(UIKeyboardType)keyboard rtl:(BOOL)rtl {
    UITextField *field = [UITextField new];
    field.text = value;
    field.placeholder = label;
    field.accessibilityLabel = label;
    field.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:([UIFont fontWithName:@"Beiruti-Medium" size:19] ?: [UIFont systemFontOfSize:19])];
    field.adjustsFontForContentSizeCategory = YES;
    field.textColor = PPProviderPrimaryTextColor();
    field.tintColor = PPProviderBrandColor();
    field.keyboardType = keyboard;
    field.textAlignment = rtl ? NSTextAlignmentRight : NSTextAlignmentLeft;
    field.semanticContentAttribute = rtl ? UISemanticContentAttributeForceRightToLeft : UISemanticContentAttributeForceLeftToRight;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.delegate = self;
    field.borderStyle = UITextBorderStyleNone;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.returnKeyType = UIReturnKeyDone;
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    return field;
}

- (UIView *)studioRow:(NSString *)title field:(UITextField *)field {
    UILabel *caption = [self studioLabel:title size:14 bold:YES style:UIFontTextStyleFootnote];
    caption.textColor = PPProviderSecondaryTextColor();
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[caption, field]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2;
    stack.layoutMargins = UIEdgeInsetsMake(12, 16, 8, 16);
    stack.layoutMarginsRelativeArrangement = YES;
    stack.backgroundColor = PPProviderSurfaceColor();
    stack.layer.cornerRadius = 14;
    return stack;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.existingPlan ? kLang(@"Providers_Plans_Edit_Action") : kLang(@"Providers_Plans_New");
    self.view.backgroundColor = PPProviderCanvasColor();
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:kLang(@"Cancel") style:UIBarButtonItemStylePlain target:self action:@selector(cancel)];
    self.navigationController.navigationBar.tintColor = PPProviderBrandColor();

    self.scrollView = [UIScrollView new];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.view addSubview:self.scrollView];

    NSString *typeTitle = PPProviderLocalizedType(self.providerType);
    if (self.existingPlan) typeTitle = PPPlanCaption(self.existingPlan);
    UILabel *sector = [self studioLabel:typeTitle size:14 bold:YES style:UIFontTextStyleSubheadline];
    sector.textColor = PPProviderSecondaryTextColor();
    UILabel *plan = [self studioLabel:(self.existingPlan ? PPProviderLocalizedText(self.existingPlan.name, self.existingPlan.planID) : self.title) size:26 bold:YES style:UIFontTextStyleTitle2];
    plan.accessibilityTraits |= UIAccessibilityTraitHeader;
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[plan, sector]];
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = 2;

    NSString *en = kLang(@"Providers_Plans_NameEn");
    NSString *ar = kLang(@"Providers_Plans_NameAr");
    BOOL percentage = [self.existingPlan.costType isEqualToString:@"percentage"];
    NSString *unit = percentage ? @"%" : (self.existingPlan.currency ?: @"QAR");
    NSString *price = [NSString stringWithFormat:@"%@ (%@)", kLang(percentage ? @"Providers_Plans_CommissionRate" : @"Providers_Plans_Price"), unit];
    NSString *commission = [NSString stringWithFormat:@"%@ (%%)", kLang(@"Providers_Plans_CommissionRate")];
    self.englishField = [self studioField:en value:PPSafeString(self.existingPlan.name[@"en"]) keyboard:UIKeyboardTypeDefault rtl:NO];
    self.arabicField = [self studioField:ar value:PPSafeString(self.existingPlan.name[@"ar"]) keyboard:UIKeyboardTypeDefault rtl:YES];
    self.priceField = [self studioField:price value:self.existingPlan && isfinite(self.existingPlan.costValue) ? @(self.existingPlan.costValue).stringValue : @"" keyboard:UIKeyboardTypeDecimalPad rtl:NO];
    self.commissionField = [self studioField:commission value:self.existingPlan && isfinite(self.existingPlan.commissionRate) ? @(self.existingPlan.commissionRate).stringValue : @"" keyboard:UIKeyboardTypeDecimalPad rtl:NO];

    UIView *enRow = [self studioRow:en field:self.englishField];
    UIView *arRow = [self studioRow:ar field:self.arabicField];
    UIView *priceRow = [self studioRow:price field:self.priceField];
    UIView *commissionRow = [self studioRow:commission field:self.commissionField];
    BOOL rtl = [Language isRTL];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, rtl ? arRow : enRow, rtl ? enRow : arRow, priceRow, commissionRow]];
    commissionRow.hidden = percentage;
    if (percentage) [stack addArrangedSubview:[self studioLabel:kLang(@"Fin_OneItemRate") size:15 bold:NO style:UIFontTextStyleFootnote]];
    [stack addArrangedSubview:[self studioLabel:kLang(@"Fin_Locked") size:15 bold:NO style:UIFontTextStyleFootnote]];
    self.billingInterval = self.existingPlan.billingInterval.length ? self.existingPlan.billingInterval : @"monthly";
    if ([self.providerType isEqualToString:@"organization"]) {
        UILabel *label = [self studioLabel:kLang(@"Providers_ApplicationDetail_Field_BillingInterval")
                                     size:14 bold:YES style:UIFontTextStyleFootnote];
        [stack addArrangedSubview:label];
        UIButton *intervalButton = [UIButton buttonWithType:UIButtonTypeSystem];
        intervalButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        intervalButton.titleLabel.adjustsFontForContentSizeCategory = YES;
        intervalButton.titleLabel.numberOfLines = 0;
        intervalButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        intervalButton.tintColor = PPProviderBrandColor();
        intervalButton.showsMenuAsPrimaryAction = YES;
        intervalButton.accessibilityLabel = label.text;
        [intervalButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        [intervalButton setTitle:PPProviderLocalizedBillingInterval(self.billingInterval) forState:UIControlStateNormal];
        intervalButton.accessibilityValue = intervalButton.currentTitle;
        NSMutableArray<UIAction *> *items = [NSMutableArray array];
        __weak typeof(self) weakEditor = self;
        __weak UIButton *weakButton = intervalButton;
        for (NSString *value in @[@"monthly", @"yearly", @"one_time"]) {
            UIAction *option = [UIAction actionWithTitle:PPProviderLocalizedBillingInterval(value) image:nil identifier:nil handler:^(UIAction *action) {
                weakEditor.billingInterval = value;
                [weakButton setTitle:action.title forState:UIControlStateNormal];
                weakButton.accessibilityValue = action.title;
            }];
            if ([value isEqualToString:self.billingInterval]) option.state = UIMenuElementStateOn;
            [items addObject:option];
        }
        intervalButton.menu = [UIMenu menuWithTitle:label.text image:nil identifier:nil options:UIMenuOptionsSingleSelection children:items];
        [stack addArrangedSubview:intervalButton];
    }
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    [stack setCustomSpacing:24 afterView:header];
    [stack setCustomSpacing:20 afterView:(rtl ? enRow : arRow)];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scrollView addSubview:stack];

    UIView *dock = [UIView new];
    dock.translatesAutoresizingMaskIntoConstraints = NO;
    dock.backgroundColor = PPProviderCanvasColor();
    [self.view addSubview:dock];
    self.saveButton = PPPlanPrimary(kLang(@"Service_Workspace_Review"));
    self.saveButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.saveButton addTarget:self action:@selector(commit) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:self.saveButton];

    UILayoutGuide *content = self.scrollView.contentLayoutGuide;
    UILayoutGuide *frame = self.scrollView.frameLayoutGuide;
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-40];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *preferredButtonWidth = [self.saveButton.widthAnchor constraintEqualToAnchor:dock.widthAnchor constant:-40];
    preferredButtonWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:dock.topAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-20],
        [stack.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:600], preferredWidth,
        [content.widthAnchor constraintEqualToAnchor:frame.widthAnchor],
        [dock.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [dock.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [dock.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [self.saveButton.topAnchor constraintEqualToAnchor:dock.topAnchor constant:10],
        [self.saveButton.bottomAnchor constraintEqualToAnchor:dock.bottomAnchor constant:-12],
        [self.saveButton.centerXAnchor constraintEqualToAnchor:dock.centerXAnchor],
        [self.saveButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:dock.leadingAnchor constant:20],
        [self.saveButton.trailingAnchor constraintLessThanOrEqualToAnchor:dock.trailingAnchor constant:-20],
        [self.saveButton.widthAnchor constraintLessThanOrEqualToConstant:600], preferredButtonWidth,
        [self.saveButton.heightAnchor constraintGreaterThanOrEqualToConstant:52]
    ]];

    UIToolbar *toolbar = [UIToolbar new];
    [toolbar sizeToFit];
    toolbar.items = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(endEditing)]];
    self.priceField.inputAccessoryView = toolbar;
    self.commissionField.inputAccessoryView = toolbar;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardDidShow:) name:UIKeyboardDidShowNotification object:nil];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)endEditing { [self.view endEditing:YES]; }
- (void)cancel {
    if (!self.committing) [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return YES;
}
- (void)textFieldDidBeginEditing:(UITextField *)field { [self revealField:field]; }
- (void)keyboardDidShow:(NSNotification *)notification {
    [self.view layoutIfNeeded];
    for (UITextField *field in @[self.englishField, self.arabicField, self.priceField, self.commissionField]) {
        if (field.isFirstResponder) [self revealField:field];
    }
}
- (void)revealField:(UITextField *)field {
    CGRect rect = [field convertRect:CGRectInset(field.bounds, -4, -20) toView:self.scrollView];
    [self.scrollView scrollRectToVisible:rect animated:!UIAccessibilityIsReduceMotionEnabled()];
}
- (void)commit {
    if (self.committing || self.navigationController.topViewController != self) return;
    NSString *nameEn = [self.englishField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSString *nameAr = [self.arabicField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    double amount = PPPlanAmount(self.priceField.text);
    BOOL itemRate = [self.existingPlan.costType isEqualToString:@"percentage"];
    NSString *rateInput = itemRate ? self.priceField.text : self.commissionField.text;
    NSNumber *validatedCommission = [PPFinanceNavigation planPercent:rateInput ?: @""];
    if (itemRate) amount = validatedCommission.doubleValue;
    double commission = validatedCommission ? validatedCommission.doubleValue : NAN;
    if (!validatedCommission) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Plans_CommissionRate") subtitle:kLang(@"Fin_RulesPercentHint")];
        return;
    }
    if (nameEn.length == 0 || nameAr.length == 0 || !isfinite(amount) || !isfinite(commission) ||
        amount < 0.0 || commission < 0.0 || commission > 100.0 ||
        (itemRate && (amount <= 0.0 || amount > 100.0))) {
        [self endEditing];
        [PPAlertHelper showWarningIn:self title:kLang(@"Error_Title") subtitle:kLang(@"Providers_Plans_Invalid_Form")];
        return;
    }
    [self endEditing];
    NSString *interval = self.billingInterval;
    PPProviderPlan *plan = self.existingPlan;
    PPProviderPlanDetailViewController *review = [PPProviderPlanDetailViewController new];
    review.title = kLang(@"PartnerSub_ReviewChange");
    [review showIdentity:[Language isRTL] ? nameAr : nameEn context:PPProviderLocalizedType(self.providerType)];
    BOOL percentage = [plan.costType isEqualToString:@"percentage"];
    NSString *currency = plan.currency ?: @"QAR";
    NSString *fee = percentage ? PPPlanPercent(amount) : PPProviderMoneyText(amount, currency);
    NSString *oldFee = plan ? PPPlanFee(plan) : nil;
    // If two distinct amounts round to the same display value, show the exact input.
    if (plan && amount != plan.costValue && [fee isEqualToString:oldFee]) {
        oldFee = [NSString stringWithFormat:@"%@ %@", @(plan.costValue), currency];
        fee = [NSString stringWithFormat:@"%@ %@", @(amount), currency];
    }
    [review addTerm:kLang(@"Providers_Plans_Tier_Fee") value:fee previous:oldFee];
    [review addTerm:kLang(@"Providers_ApplicationDetail_Field_BillingInterval")
              value:PPProviderLocalizedBillingInterval(interval) previous:plan ? PPProviderLocalizedBillingInterval(plan.billingInterval) : nil];
    if (!percentage) [review addTerm:kLang(@"Providers_Plans_Commission_Tag") value:PPPlanPercent(commission) previous:plan ? PPPlanPercent(plan.commissionRate) : nil];
    [review addTerm:kLang(@"Providers_Plans_NameAr") value:nameAr previous:plan ? PPSafeString(plan.name[@"ar"]) : nil];
    [review addTerm:kLang(@"Providers_Plans_NameEn") value:nameEn previous:plan ? PPSafeString(plan.name[@"en"]) : nil];
    [review addTerm:kLang(@"Fin_Features") value:plan ? PPPlanBenefitSummary(plan) : kLang(@"Providers_Plans_No_Features") previous:nil];
    [review.rows addArrangedSubview:PPPlanLabel(kLang(@"Fin_Locked"), UIFontTextStyleFootnote, 16, NO)];
    UIButton *save = PPPlanPrimary(kLang(@"Save"));
    [review.rows addArrangedSubview:save];
    __weak typeof(self) weakSelf = self;
    [save addAction:[UIAction actionWithHandler:^(UIAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.committing) return;
        UIViewController *visible = self.navigationController.topViewController;
        if (!PPPlanMayManage() || (plan && !PPPlanHasFeatures(plan))) {
            [PPAlertHelper showWarningIn:visible title:kLang(@"Error_Title") subtitle:!PPPlanMayManage() ? kLang(@"Fin_Access") : kLang(@"Providers_Plans_LoadFailed")];
            return;
        }
        self.committing = YES;
        self.saveButton.enabled = NO;
        visible.navigationItem.hidesBackButton = YES;
        self.navigationController.modalInPresentation = YES;
        void (^callback)(NSString *, NSString *, double, double, NSString *) = self.onSave;
        [self.navigationController dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:^{
            if (callback) callback(nameEn, nameAr, amount, commission, interval);
        }];
    }] forControlEvents:UIControlEventTouchUpInside];
    [self.navigationController pushViewController:review animated:!UIAccessibilityIsReduceMotionEnabled()];
}
@end

@interface PPProviderPlanCardCell : UITableViewCell
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *contextLabel;
@property (nonatomic, strong) UILabel *termsLabel;
@property (nonatomic, strong) UILabel *benefitsLabel;
@property (nonatomic, strong) UILabel *subscribersLabel;
@end

@implementation PPProviderPlanCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = PPProviderCanvasColor();
    self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    self.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    _nameLabel = PPPlanLabel(@"", UIFontTextStyleTitle3, 22, YES);
    _contextLabel = PPPlanLabel(@"", UIFontTextStyleSubheadline, 16, NO);
    _termsLabel = PPPlanLabel(@"", UIFontTextStyleBody, 18, YES);
    _benefitsLabel = PPPlanLabel(@"", UIFontTextStyleSubheadline, 16, NO);
    _subscribersLabel = PPPlanLabel(@"", UIFontTextStyleFootnote, 15, NO);
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_nameLabel, _contextLabel, _termsLabel, _benefitsLabel, _subscribersLabel]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2;
    [stack setCustomSpacing:9 afterView:_contextLabel];
    [self.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-6],
        [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-16]
    ]];
    return self;
}

- (void)configureWithPlan:(PPProviderPlan *)plan count:(NSNumber *)count {
    self.nameLabel.text = PPProviderLocalizedText(plan.name, plan.planID);
    self.contextLabel.text = PPPlanCaption(plan);
    self.termsLabel.text = [NSString stringWithFormat:@"%@ · %@", PPPlanFee(plan), PPProviderLocalizedBillingInterval(plan.billingInterval)];
    NSString *benefits = PPPlanHasFeatures(plan) ? @(plan.featureDocuments.count).stringValue : kLang(@"Providers_NotAvailable");
    self.benefitsLabel.text = [NSString stringWithFormat:@"%@ %@ · %@ %@", kLang(@"Fin_Commission"),
                               PPPlanPercent(plan.commissionRate), kLang(@"Providers_ApplicationDetail_Field_Features"), benefits];
    self.subscribersLabel.text = PPPlanSubscribers(count);
    self.accessibilityLabel = [@[self.nameLabel.text, self.contextLabel.text, self.termsLabel.text,
                                 self.benefitsLabel.text, self.subscribersLabel.text] componentsJoinedByString:@", "];
}
@end

// MARK: - PPProviderPlansViewController Implementation

@interface PPProviderPlansViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>

// Navigation Bar
@property (nonatomic, strong) UIView *customNavBar;
@property (nonatomic, weak) UILabel *detailCountLabel;
@property (nonatomic, copy) NSString *detailPlanID;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) UIButton *addPlanButton;

// Main Content
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) UILabel *stateLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

// Header Components
@property (nonatomic, strong) UIView *tableHeaderView;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UIButton *filterButton;
@property (nonatomic, copy) NSString *selectedSectorFilter;
@property (nonatomic, strong) UITextField *searchTextField;
@property (nonatomic, strong) UILabel *searchCountLabel;

// State Data
@property (nonatomic, strong) NSArray<PPProviderPlan *> *allPlans;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *subscriberCounts;
@property (nonatomic, assign) NSUInteger metadataGeneration;
@property (nonatomic, strong) NSArray<PPProviderPlan *> *filteredPlans;
@property (nonatomic, strong) NSError *currentError;
@property (nonatomic, assign) BOOL isLoading;
@property (nonatomic, assign) BOOL isMutating;
@property (nonatomic, assign) BOOL canManage;

@end

@implementation PPProviderPlansViewController

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor ppBackground];
    self.allPlans = @[];
    self.filteredPlans = @[];
    self.selectedSectorFilter = nil;

    [self pp_evaluatePermissions];
    [self pp_setupCustomNavBar];
    [self pp_setupTableView];
    [self pp_buildTableHeader];
    [self loadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self pp_updateHeaderFrame];
}

#pragma mark - Permissions

- (void)pp_evaluatePermissions {
    PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
    BOOL canView = [staff hasPermission:kStaffPermProvidersView];
    self.canManage = PPPlanMayManage();
    if (!canView && !self.canManage) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.navigationController) {
                [self.navigationController popViewControllerAnimated:YES];
            } else {
                [self dismissViewControllerAnimated:YES completion:nil];
            }
        });
    }
    self.addPlanButton.hidden = !self.canManage;
}

#pragma mark - Navigation Bar

- (void)pp_setupCustomNavBar {
    if (self.isEmbeddedInTab) return;
    self.backButton = [self pp_BackButtonWithSystemName:PPNavBackSymbolName() action:@selector(pp_handleBackAction)];
    self.backButton.accessibilityLabel = kLang(@"Back");
    UILabel *heading = PPPlanLabel(kLang(@"Providers_Plans_Title"), UIFontTextStyleHeadline, 19, YES);
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    heading.textAlignment = NSTextAlignmentCenter;
    self.addPlanButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.addPlanButton.tintColor = PPProviderBrandColor();
    self.addPlanButton.accessibilityLabel = kLang(@"Providers_Plans_New");
    [self.addPlanButton setImage:[UIImage systemImageNamed:@"plus"] forState:UIControlStateNormal];
    [self.addPlanButton addTarget:self action:@selector(pp_presentNewPlanForm) forControlEvents:UIControlEventTouchUpInside];
    self.addPlanButton.hidden = !self.canManage;
    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[self.backButton, heading, self.addPlanButton]];
    self.customNavBar = bar;
    bar.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.alignment = UIStackViewAlignmentCenter;
    [self.view addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:10],
        [bar.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-10],
        [self.backButton.heightAnchor constraintEqualToConstant:44],
        [self.backButton.widthAnchor constraintEqualToConstant:44],
        [self.addPlanButton.heightAnchor constraintEqualToConstant:44.0]
    ]];
    if (self.canManage) [self.addPlanButton.widthAnchor constraintEqualToConstant:44].active = YES;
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

#pragma mark - Table View Setup

- (void)pp_setupTableView {
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = [UIColor ppBackground];
    self.tableView.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.tableView.separatorColor = UIColor.separatorColor;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 145.0;
    self.tableView.showsVerticalScrollIndicator = NO;
    // The parent tab inset or native safe area already reserves the dock.
    self.tableView.contentInset = UIEdgeInsetsMake(6.0, 0.0, 16.0, 0.0);
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:[PPProviderPlanCardCell class] forCellReuseIdentifier:PPPlanCellIdentifier];
    [self.view addSubview:self.tableView];

    // Refresh Control
    self.refreshControl = [UIRefreshControl new];
    self.refreshControl.tintColor = [UIColor ppPrimary];
    [self.refreshControl addTarget:self action:@selector(loadData) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = self.refreshControl;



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

#pragma mark - Catalog overview

- (void)pp_buildTableHeader {
    UIStackView *overview = [UIStackView new];
    overview.axis = UILayoutConstraintAxisVertical;
    overview.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    overview.spacing = 10;
    overview.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(12, 20, 6, 20);
    overview.layoutMarginsRelativeArrangement = YES;
    overview.backgroundColor = PPProviderCanvasColor();
    self.tableHeaderView = overview;

    if (self.isEmbeddedInTab) {
        UILabel *heading = PPPlanLabel(kLang(@"Providers_Plans_Title"), UIFontTextStyleTitle1, 30, YES);
        heading.accessibilityTraits |= UIAccessibilityTraitHeader;
        [overview addArrangedSubview:heading];
        [overview setCustomSpacing:3 afterView:heading];
    }
    self.summaryLabel = PPPlanLabel(@"", UIFontTextStyleSubheadline, 16, NO);
    self.summaryLabel.hidden = YES;
    [overview addArrangedSubview:self.summaryLabel];
    if (self.isEmbeddedInTab && self.canManage) {
        self.addPlanButton = PPPlanPrimary(kLang(@"Providers_Plans_New"));
        [self.addPlanButton addTarget:self action:@selector(pp_presentNewPlanForm) forControlEvents:UIControlEventTouchUpInside];
        [overview addArrangedSubview:self.addPlanButton];
    }
    UISearchTextField *search = [UISearchTextField new];
    search.placeholder = kLang(@"Providers_Plans_SearchPlaceholder");
    search.accessibilityLabel = search.placeholder;
    search.textAlignment = [Language alignmentForCurrentLanguage];
    search.font = PPPlanLabel(@"", UIFontTextStyleBody, 17, NO).font;
    search.adjustsFontForContentSizeCategory = YES;
    search.autocorrectionType = UITextAutocorrectionTypeNo;
    search.returnKeyType = UIReturnKeySearch;
    search.delegate = self;
    [search addTarget:self action:@selector(pp_searchTextChanged:) forControlEvents:UIControlEventEditingChanged];
    [search.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
    self.searchTextField = search;
    [overview addArrangedSubview:search];

    self.filterButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.filterButton.showsMenuAsPrimaryAction = YES;
    [self.filterButton setImage:[UIImage systemImageNamed:@"line.3.horizontal.decrease.circle"] forState:UIControlStateNormal];
    self.filterButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    self.filterButton.titleLabel.font = PPPlanLabel(@"", UIFontTextStyleHeadline, 17, YES).font;
    self.filterButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.filterButton.titleLabel.numberOfLines = 0;
    self.filterButton.tintColor = PPProviderBrandColor();
    [self.filterButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [overview addArrangedSubview:self.filterButton];
    [self pp_updateFilterMenu];

    self.searchCountLabel = PPPlanLabel(@"", UIFontTextStyleFootnote, 15, NO);
    self.searchCountLabel.hidden = YES;
    [overview addArrangedSubview:self.searchCountLabel];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    self.stateLabel = PPPlanLabel(@"", UIFontTextStyleBody, 18, NO);
    self.stateLabel.textAlignment = NSTextAlignmentCenter;
    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.retryButton.tintColor = PPProviderBrandColor();
    [self.retryButton setTitle:kLang(@"Providers_TryAgain") forState:UIControlStateNormal];
    self.retryButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.retryButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.retryButton.titleLabel.numberOfLines = 0;
    [self.retryButton addTarget:self action:@selector(loadData) forControlEvents:UIControlEventTouchUpInside];
    NSLayoutConstraint *retryHeight = [self.retryButton.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    retryHeight.priority = UILayoutPriorityDefaultHigh;
    retryHeight.active = YES;
    [overview addArrangedSubview:self.spinner];
    [overview addArrangedSubview:self.stateLabel];
    [overview addArrangedSubview:self.retryButton];
    self.tableView.tableHeaderView = overview;
}

- (void)pp_updateFilterMenu {
    NSArray *types = @[@"", @"delivery_company", @"marketplace", @"pharmacy", @"vet", @"service", @"organization"];
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSString *key in types) {
        NSString *title = key.length ? PPProviderLocalizedType(key) : kLang(@"Providers_Plans_Filter_All");
        UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(__unused UIAction *sender) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.selectedSectorFilter = key.length ? key : nil;
            [self pp_updateFilterMenu];
            [self pp_applyFiltersAndReload];
        }];
        if ([key isEqualToString:self.selectedSectorFilter ?: @""]) {
            action.state = UIMenuElementStateOn;
            [self.filterButton setTitle:title forState:UIControlStateNormal];
            self.filterButton.accessibilityLabel = kLang(@"Providers_Type_Title");
            self.filterButton.accessibilityValue = title;
        }
        [actions addObject:action];
    }
    self.filterButton.menu = [UIMenu menuWithTitle:kLang(@"Providers_Type_Title") image:nil identifier:nil options:UIMenuOptionsSingleSelection children:actions];
}

- (void)pp_updateHeaderFrame {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (!self.tableHeaderView || width <= 0.0) return;
    self.tableHeaderView.frame = CGRectMake(0, 0, width, MAX(self.tableHeaderView.frame.size.height, 1.0));
    CGSize size = [self.tableHeaderView systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                                      withHorizontalFittingPriority:UILayoutPriorityRequired
                                            verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(self.tableHeaderView.frame.size.height - ceil(size.height)) > 0.5) {
        self.tableHeaderView.frame = CGRectMake(0, 0, width, ceil(size.height));
        self.tableView.tableHeaderView = self.tableHeaderView;
    }
}

#pragma mark - Search & Filtering

- (void)pp_searchTextChanged:(UITextField *)sender {
    [self pp_applyFiltersAndReload];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)pp_applyFiltersAndReload {
    NSString *query = [self.searchTextField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    NSString *sector = self.selectedSectorFilter.lowercaseString;

    NSMutableArray<PPProviderPlan *> *results = [NSMutableArray array];
    for (PPProviderPlan *plan in self.allPlans) {
        // Sector Filter
        if (sector.length > 0 && ![plan.providerType.lowercaseString isEqualToString:sector]) {
            continue;
        }

        // Query Search
        if (query.length > 0) {
            NSString *nameAr = PPSafeString(plan.name[@"ar"]).lowercaseString;
            NSString *nameEn = PPSafeString(plan.name[@"en"]).lowercaseString;
            NSString *pType = PPProviderLocalizedType(plan.providerType).lowercaseString;
            NSString *interval = PPProviderLocalizedBillingInterval(plan.billingInterval).lowercaseString;

            BOOL matches = [nameAr containsString:query] ||
                           [nameEn containsString:query] ||
                           [pType containsString:query] ||
                           [interval containsString:query];
            if (!matches) continue;
        }

        [results addObject:plan];
    }

    self.filteredPlans = results.copy;
    self.searchCountLabel.hidden = !query.length && !sector.length;
    self.searchCountLabel.text = [NSString stringWithFormat:kLang(@"Providers_Visible_Format"), (long long)self.filteredPlans.count];
    [self pp_updateState];
    [self.tableView reloadData];
}

#pragma mark - Data Loading

- (void)loadSubscriberCounts {
    self.subscriberCounts = NSMutableDictionary.dictionary;
    NSUInteger generation = ++self.metadataGeneration;
    NSArray *ids = [self.allPlans valueForKey:@"planID"];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger offset = 0; offset < ids.count; offset += 30) {
        NSArray *page = [ids subarrayWithRange:NSMakeRange(offset, MIN(30, ids.count - offset))];
        [[PPProviderService shared] fetchSubscriptionWorkspace:@{@"planIds":page} shouldContinue:^BOOL{
            return weakSelf && generation == weakSelf.metadataGeneration;
        } completion:^(NSDictionary *result, NSError *error) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.metadataGeneration || error) return;
            for (NSDictionary *item in result[@"plans"]) self.subscriberCounts[item[@"id"]] = item[@"subscriberCount"];
            if (self.detailCountLabel) self.detailCountLabel.text = PPPlanSubscribers(self.subscriberCounts[self.detailPlanID]);
            [self.tableView reloadData];
        }];
    }
}

- (void)loadData {
    if (self.isLoading || self.isMutating) return;
    self.isLoading = YES;
    self.currentError = nil;
    [self pp_updateState];

    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] fetchPlansWithCompletion:^(NSArray<PPProviderPlan *> *plans, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.isLoading = NO;
            [self.refreshControl endRefreshing];
            self.currentError = error;
            if (!error) {
                self.allPlans = plans ?: @[];
                [self loadSubscriberCounts];
                [self pp_updateSummary];
                [self pp_applyFiltersAndReload];
            } else {
                [self pp_updateState];
                if (self.allPlans.count > 0) {
                    [PPAlertHelper showAlertIn:self title:kLang(@"Providers_Plans_LoadFailed") subtitle:kLang(@"Providers_Load_Error_Subtitle")];
                }
            }
        });
    }];
}

- (void)pp_updateSummary {
    NSUInteger total = self.allPlans.count;
    NSUInteger active = 0;
    NSUInteger totalFeatures = 0;
    double commissionSum = 0.0;

    for (PPProviderPlan *plan in self.allPlans) {
        if ([plan.status.lowercaseString isEqualToString:@"active"]) active++;
        totalFeatures += MAX(plan.featureCount, 0);
        commissionSum += plan.commissionRate;
    }

    double avgCommission = total > 0 ? (commissionSum / (double)total) : 0.0;

    NSString *summary = [NSString stringWithFormat:kLang(@"Providers_Plans_Summary_Format"),
                         (unsigned long)total, (unsigned long)active, (unsigned long)totalFeatures];
    self.summaryLabel.text = [NSString stringWithFormat:@"%@\n%@ · %.1f%%", summary,
                              kLang(@"Providers_Plans_Bento_AvgCommission"), avgCommission];
    if (!isfinite(avgCommission)) self.summaryLabel.text = summary;
    self.summaryLabel.hidden = total == 0;
}

- (void)pp_updateState {
    self.addPlanButton.enabled = self.canManage && !self.isLoading && !self.isMutating;
    self.retryButton.hidden = !self.currentError || self.isLoading;
    self.stateLabel.hidden = self.filteredPlans.count > 0 && !self.currentError;
    if (self.isLoading && self.allPlans.count == 0) [self.spinner startAnimating];
    else [self.spinner stopAnimating];
    if (self.isLoading) {
        self.stateLabel.text = kLang(@"Providers_Plans_Loading");
    } else if (self.currentError) {
        self.stateLabel.text = kLang(@"Providers_Plans_LoadFailed");
    } else if (!self.searchCountLabel.hidden) {
        self.stateLabel.text = kLang(@"Branches_NoResults_Title");
    } else {
        self.stateLabel.text = self.canManage ? [NSString stringWithFormat:@"%@\n%@", kLang(@"Providers_Plans_Empty"), kLang(@"Providers_Plans_Empty_Subtitle")] : kLang(@"Providers_Plans_Empty");
    }
    [self pp_updateHeaderFrame];
}

#pragma mark - Table View Data Source & Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return self.filteredPlans.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PPProviderPlanCardCell *cell = [tableView dequeueReusableCellWithIdentifier:PPPlanCellIdentifier forIndexPath:indexPath];
    PPProviderPlan *plan = self.filteredPlans[(NSUInteger)indexPath.row];
    [cell configureWithPlan:plan count:self.subscriberCounts[plan.planID]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.filteredPlans.count) return;
    PPProviderPlan *plan = self.filteredPlans[(NSUInteger)indexPath.row];
    [self pp_presentPlanDetailViewController:plan];
}

#pragma mark - Plan Actions & Presenters

- (void)pp_presentPlanDetailViewController:(PPProviderPlan *)plan {
    [PPFunc pp_playSelectionEffect];
    [self.view endEditing:YES];
    NSString *title = PPProviderLocalizedText(plan.name, plan.planID);
    PPProviderPlanDetailViewController *detail = [PPProviderPlanDetailViewController new];
    detail.title = kLang(@"Details");
    detail.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:detail action:@selector(close)];
    [detail showIdentity:title context:PPPlanCaption(plan)];
    UILabel *countLabel = PPPlanLabel(PPPlanSubscribers(self.subscriberCounts[plan.planID]), UIFontTextStyleSubheadline, 16, NO);
    self.detailCountLabel = countLabel;
    self.detailPlanID = plan.planID;
    [detail.rows addArrangedSubview:countLabel];
    [detail addTerm:kLang(@"Providers_Plans_Tier_Fee") value:PPPlanFee(plan) previous:nil];
    [detail addTerm:kLang(@"Providers_ApplicationDetail_Field_BillingInterval") value:PPProviderLocalizedBillingInterval(plan.billingInterval) previous:nil];
    [detail addTerm:kLang(@"Providers_Plans_Commission_Tag") value:PPPlanPercent(plan.commissionRate) previous:nil];
    if (plan.trialDays > 0) [detail addTerm:kLang(@"Providers_Plans_Trial_Days") value:@(plan.trialDays).stringValue previous:nil];
    if (self.canManage && PPPlanMayManage()) {
        UIButton *actions = PPPlanPrimary(kLang(@"Providers_Plans_Actions"));
        [detail.rows addArrangedSubview:actions];
        __weak typeof(self) weakSelf = self;
        __weak PPProviderPlanDetailViewController *weakDetail = detail;
        [actions addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            [weakSelf pp_showActionsForPlan:plan in:weakDetail];
        }] forControlEvents:UIControlEventTouchUpInside];
    }
    [detail addTerm:kLang(@"Fin_Features") value:PPPlanBenefitSummary(plan) previous:nil];
    [detail.rows addArrangedSubview:PPPlanLabel(kLang(@"Fin_Locked"), UIFontTextStyleFootnote, 16, NO)];
    [detail addTerm:kLang(@"Providers_ApplicationDetail_Field_PlanCode") value:plan.code previous:nil];
    [detail addTerm:kLang(@"Providers_ApplicationDetail_Field_PlanID") value:plan.planID previous:nil];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:detail];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    navigation.navigationBar.tintColor = PPProviderBrandColor();
    navigation.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    navigation.sheetPresentationController.prefersGrabberVisible = YES;
    [self presentViewController:navigation animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}

- (void)pp_showActionsForPlan:(PPProviderPlan *)plan in:(UIViewController *)detail {
    if (!detail || !self.canManage || !PPPlanMayManage() || self.isMutating) return;
    if (self.isLoading || self.currentError || ![self.allPlans containsObject:plan]) {
        [PPAlertHelper showWarningIn:detail title:kLang(@"Providers_Plans_LoadFailed") subtitle:kLang(@"PartnerSub_PlanChanged")];
        return;
    }
    BOOL isActive = [plan.status.lowercaseString isEqualToString:@"active"];
    NSString *toggleTitle = isActive ? kLang(@"Fin_Archive") : kLang(@"Fin_Restore");
    NSNumber *count = self.subscriberCounts[plan.planID];
    NSMutableArray *options = [@[kLang(@"Providers_Plans_Edit_Action"), kLang(@"Fin_Features"), toggleTitle] mutableCopy];
    if ([plan.status.lowercaseString isEqual:@"inactive"] && count && count.integerValue == 0) [options addObject:kLang(@"Delete")];
    __weak typeof(self) weakSelf = self;
    __weak UIViewController *weakDetail = detail;
    [PPAlertHelper showOptionsIn:detail title:PPProviderLocalizedText(plan.name, plan.planID)
                        subtitle:PPPlanSubscribers(count) options:options cancelTitle:kLang(@"Cancel") selection:^(NSUInteger index) {
        [weakDetail.navigationController dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.canManage || !PPPlanMayManage() || self.isMutating || ![self.allPlans containsObject:plan]) return;
            switch (index) {
                case 0: [self pp_presentEditPlanForm:plan]; break;
                case 1: [self pp_editFeatures:plan]; break;
                case 2: [self pp_togglePlanStatus:plan]; break;
                case 3: [self pp_confirmDeletePlan:plan]; break;
                default: break;
            }
        }];
    }];
}

- (void)pp_editFeatures:(PPProviderPlan *)plan {
    if (!PPPlanHasPricing(plan)) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Plans_LoadFailed") subtitle:kLang(@"Providers_Plans_Invalid_Form")];
        return;
    }
    NSMutableDictionary *payload = [self pp_editablePlanPayload:plan];
    if (!payload) return;
    __weak typeof(self) weakSelf = self;
    UIViewController *editor = [PPPlanFeatureEditor editor:payload[@"features"] save:^(NSArray *features) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.canManage || self.isMutating || ![self.allPlans containsObject:plan]) return;
        payload[@"features"] = features;
        [self pp_savePlanPayload:payload];
    }];
    [self presentViewController:editor animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}

// Full edits must preserve every field and never overwrite an incomplete feature read.
- (NSMutableDictionary *)pp_editablePlanPayload:(PPProviderPlan *)plan {
    if (!PPPlanMayManage()) return nil;
    if (!plan) return [NSMutableDictionary dictionary];
    if (!plan.planID.length || !plan.currency.length || !plan.featureDocumentsLoaded || plan.featureDocuments.count < plan.features.count) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Plans_LoadFailed") subtitle:kLang(@"Providers_Load_Error_Subtitle")];
        return nil;
    }
    NSMutableArray *features = [NSMutableArray array];
    NSArray *keys = @[@"featureId", @"featureKey", @"title", @"description", @"enabled", @"sortOrder", @"limitValue"];
    for (NSDictionary *source in plan.featureDocuments) {
        NSMutableDictionary *feature = [NSMutableDictionary dictionary];
        for (NSString *key in keys) if (source[key]) feature[key] = source[key];
        [features addObject:feature];
    }
    return [@{ @"id": plan.planID, @"providerType": plan.providerType, @"status": plan.status,
        @"name": plan.name, @"description": plan.planDescription, @"code": plan.code,
        @"costType": plan.costType, @"costValue": @(plan.costValue), @"priceAmount": @(plan.costValue),
        @"currency": plan.currency, @"billingInterval": plan.billingInterval,
        @"percentageBasis": plan.percentageBasis, @"percentageCustomLabel": plan.percentageCustomLabel,
        @"platformCommissionRate": @(plan.commissionRate), @"trialDays": @(plan.trialDays),
        @"rank": @(plan.rank), @"recommended": @(plan.isRecommended), @"features": features
    } mutableCopy];
}

- (void)pp_togglePlanStatus:(PPProviderPlan *)plan {
    BOOL isActive = [plan.status.lowercaseString isEqualToString:@"active"];
    if (!isActive && !PPPlanHasPricing(plan)) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Plans_LoadFailed") subtitle:kLang(@"Providers_Plans_Invalid_Form")];
        return;
    }
    if (plan.planID.length && PPPlanMayManage()) {
        [self pp_savePlanPayload:@{@"id":plan.planID, @"isActive":@(!isActive)}];
    }
}

- (NSUInteger)pp_planCountForType:(NSString *)providerType {
    NSUInteger count = 0;
    for (PPProviderPlan *plan in self.allPlans) {
        if ([plan.providerType isEqualToString:providerType]) count++;
    }
    return count;
}

- (void)pp_presentNewPlanForm {
    [PPFunc pp_playSelectionEffect];
    if (!self.canManage || self.isMutating) return;

    if (!PPPlanMayManage()) return;
    if (self.isLoading) return;
    if (self.currentError) {
        [self loadData];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:kLang(@"Providers_Plans_SelectType")
                                                                    message:kLang(@"Providers_Plans_SelectType_Subtitle")
                                                             preferredStyle:UIAlertControllerStyleActionSheet];

    NSArray<NSDictionary *> *typeOptions = @[
        @{@"value": @"delivery_company", @"title": PPProviderLocalizedType(@"delivery_company")},
        @{@"value": @"service", @"title": PPProviderLocalizedType(@"service")},
        @{@"value": @"marketplace", @"title": PPProviderLocalizedType(@"marketplace")},
        @{@"value": @"pharmacy", @"title": PPProviderLocalizedType(@"pharmacy")},
        @{@"value": @"vet", @"title": PPProviderLocalizedType(@"vet")},
        @{@"value": @"organization", @"title": PPProviderLocalizedType(@"organization")},
    ];

    for (NSDictionary *opt in typeOptions) {
        NSString *type = opt[@"value"];
        NSUInteger count = [self pp_planCountForType:type];
        NSString *title = [NSString stringWithFormat:@"%@  (%lu/%lu)", opt[@"title"],
                           (unsigned long)count, (unsigned long)PPPlanLimitPerProviderType];
        UIAlertAction *pick = [UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [self pp_showPlanInputFormForType:type existingPlan:nil];
        }];
        pick.enabled = count < PPPlanLimitPerProviderType;
        [sheet addAction:pick];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) {
        popover.sourceView = self.addPlanButton;
        popover.sourceRect = self.addPlanButton.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pp_presentEditPlanForm:(PPProviderPlan *)plan {
    [self pp_showPlanInputFormForType:plan.providerType existingPlan:plan];
}

- (void)pp_showPlanInputFormForType:(NSString *)providerType existingPlan:(PPProviderPlan * _Nullable)existingPlan {
    if (!self.canManage || self.isMutating) return;
    PPProviderPlanEditViewController *editor = [PPProviderPlanEditViewController new];
    editor.providerType = providerType;
    editor.existingPlan = existingPlan;
    __weak typeof(self) weakSelf = self;
    editor.onSave = ^(NSString *nameEn, NSString *nameAr, double amount, double commission, NSString *interval) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.canManage || self.isMutating) return;
        if (existingPlan && ![self.allPlans containsObject:existingPlan]) {
            [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Plans_LoadFailed") subtitle:kLang(@"PartnerSub_PlanChanged")];
            return;
        }
        NSMutableDictionary *payload = [self pp_editablePlanPayload:existingPlan];
        if (!payload) return;
        if (!existingPlan) {
            [payload addEntriesFromDictionary:@{@"providerType": providerType, @"status": @"active",
                @"description": @{@"en": @"", @"ar": @""}, @"costType": @"price",
                @"currency": @"QAR", @"rank": @([self pp_planCountForType:providerType]), @"features": @[]}];
        }
        payload[@"name"] = @{@"en": nameEn, @"ar": nameAr};
        payload[@"costValue"] = @(amount);
        payload[@"priceAmount"] = @(amount);
        payload[@"billingInterval"] = interval;
        payload[@"platformCommissionRate"] = @(commission);
        [self pp_savePlanPayload:payload];
    };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:editor];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    navigation.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    navigation.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.largeDetent];
    navigation.sheetPresentationController.prefersGrabberVisible = YES;
    [self presentViewController:navigation animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}

- (void)pp_savePlanPayload:(NSDictionary *)payload {
    if (!PPPlanMayManage() || self.isMutating) return;
    if (![payload[@"id"] length] && [self pp_planCountForType:payload[@"providerType"]] >= PPPlanLimitPerProviderType) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Limit_Title") subtitle:kLang(@"Providers_Plans_CatalogFull")];
        return;
    }
    self.isMutating = YES;
    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] savePlan:payload completion:^(NSString *planID, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.isMutating = NO;
            if (error) {
                id details = error.userInfo[@"details"] ?: error.userInfo[@"FIRFunctionsErrorDetailsKey"];
                if ([details isKindOfClass:NSDictionary.class] && [details[@"reason"] isEqual:@"PROVIDER_TYPE_PLAN_LIMIT"]) {
                    [PPAlertHelper showWarningIn:self title:kLang(@"Providers_Limit_Title") subtitle:kLang(@"Providers_Plans_CatalogFull")];
                    [self loadData];
                    return;
                }
                [PPAlertHelper showAlertIn:self title:kLang(@"Error_Title") subtitle:error.localizedDescription];
                return;
            }
            (void)planID;
            [PPFunc pp_playSuccessEffect];
            [self loadData];
        });
    }];
}

- (void)pp_confirmDeletePlan:(PPProviderPlan *)plan {
    [PPAlertHelper showDestructiveConfirmationIn:self
                                title:kLang(@"Providers_Plans_Delete_Title")
                             subtitle:kLang(@"Providers_Plans_Delete_Explanation")
                        confirmButton:kLang(@"Delete")
                         cancelButton:kLang(@"Cancel")
                                 icon:nil
                         confirmBlock:^(__unused NSString * _Nullable text, __unused BOOL didConfirm) {
        [self pp_deletePlan:plan];
    } cancelBlock:nil];
}

- (void)pp_deletePlan:(PPProviderPlan *)plan {
    NSNumber *count = self.subscriberCounts[plan.planID];
    if (!count || count.integerValue != 0 || ![plan.status.lowercaseString isEqual:@"inactive"]) return;
    if (!PPPlanMayManage() || self.isMutating) return;
    self.isMutating = YES;
    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] deletePlan:plan.planID completion:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.isMutating = NO;
            if (error) {
                [PPAlertHelper showAlertIn:self title:kLang(@"Error_Title") subtitle:error.localizedDescription];
                return;
            }
            [PPFunc pp_playSuccessEffect];
            [self loadData];
        });
    }];
}

@end
