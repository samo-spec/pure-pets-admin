#import "PPProviderSubscriptionsViewController.h"
#import "PPProviderService.h"
#import "PPProviderUI.h"
#import "PPProviderSubscriptionPresentation.h"
#import "PPDesignTokens.h"
#import "PPStaffAuth.h"
#import "PurePetsAdmin-Swift.h"
#import "PPAlertHelper.h"
#import <math.h>
#import <CommonCrypto/CommonDigest.h>
#import "Language.h"
#import "Styling.h"
#import "PPFirebaseCompat.h"

static NSString *PPSSubString(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
static NSDictionary *PPSSubDict(id value) { return [value isKindOfClass:NSDictionary.class] ? value : @{}; }
static NSArray *PPSSubArray(id value) { return [value isKindOfClass:NSArray.class] ? value : @[]; }
static NSString *PPSSubKey(NSString *prefix, NSString *value) { return kLang([prefix stringByAppendingString:value]); }
static NSString *PPSSubStatus(NSString *value) { return PPSSubKey(@"PartnerSub_Status_", value); }
static NSString *PPSSubAction(NSString *value) { return PPSSubKey(@"PartnerSub_Action_", value); }
static NSString *PPSSubStatusSymbol(NSString *status) {
    if ([status isEqualToString:@"active"]) return @"checkmark.circle.fill";
    if ([status isEqualToString:@"paused"]) return @"pause.circle.fill";
    if ([status isEqualToString:@"expired"]) return @"exclamationmark.circle.fill";
    if ([status isEqualToString:@"cancelled"]) return @"xmark.circle.fill";
    if ([status isEqualToString:@"unmanaged"]) return @"questionmark.circle.fill";
    return @"tray.2.fill";
}
static NSString *PPSSubDate(id value) {
    if (![value isKindOfClass:NSNumber.class]) return kLang(@"PartnerSub_NoEnd");
    return PPProviderDateText([NSDate dateWithTimeIntervalSince1970:[value doubleValue] / 1000.0]);
}
static NSString *PPSSubIsolate(NSString *text) {
    return text.length ? [NSString stringWithFormat:@"\u2068%@\u2069", text] : @"";
}
static NSString *PPSSubEndDate(NSDictionary *subscription) {
    id end = subscription[@"expiresAt"];
    if ([end isKindOfClass:NSNumber.class] && isfinite([end doubleValue])) return PPSSubDate(end);
    BOOL oneTime = [PPSSubDict(subscription[@"planSnapshot"])[@"billingInterval"] isEqual:@"one_time"];
    return kLang(oneTime && (!end || end == NSNull.null) ? @"PartnerSub_NoEnd" : @"PartnerSub_DateUnset");
}
static UILabel *PPSSubLabel(UIFontTextStyle style, BOOL bold) {
    UILabel *label = [UILabel new]; label.numberOfLines = 0;
    CGFloat size = [style isEqualToString:UIFontTextStyleTitle2] ? 24 : [style isEqualToString:UIFontTextStyleFootnote] ? 13 : bold ? 17 : 15;
    UIFont *base = bold ? [Styling fontBold:size] : [Styling fontRegular:size];
    label.font = [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:base];
    label.adjustsFontForContentSizeCategory = YES; label.textColor = PPProviderPrimaryTextColor();
    label.textAlignment = Language.alignmentForCurrentLanguage;
    return label;
}
static BOOL PPSSubCommandWasRejected(NSError *error) {
    if (![error.domain isEqualToString:FIRFunctionsErrorDomain]) return NO;
    return [@[@(FIRFunctionsErrorCodeInvalidArgument), @(FIRFunctionsErrorCodeNotFound),
              @(FIRFunctionsErrorCodeAlreadyExists), @(FIRFunctionsErrorCodePermissionDenied),
              @(FIRFunctionsErrorCodeFailedPrecondition), @(FIRFunctionsErrorCodeAborted),
              @(FIRFunctionsErrorCodeUnauthenticated)] containsObject:@(error.code)];
}

static NSString *PPSSubCommandFailure(NSError *error) {
    if (![error.domain isEqualToString:FIRFunctionsErrorDomain]) return kLang(@"PartnerSub_CommandRejected");
    if (error.code == FIRFunctionsErrorCodeUnauthenticated) return kLang(@"PartnerSub_SessionEnded");
    if (error.code == FIRFunctionsErrorCodePermissionDenied) return kLang(@"PartnerSub_ManagePermission");
    if (error.code == FIRFunctionsErrorCodeNotFound) return kLang(@"PartnerSub_PartnerUnavailable");
    if (error.code == FIRFunctionsErrorCodeAlreadyExists) return kLang(@"PartnerSub_CommandConflict");
    if (error.code == FIRFunctionsErrorCodeAborted) {
        NSDictionary *details = PPSSubDict(error.userInfo[FIRFunctionsErrorDetailsKey]);
        return kLang([PPSSubString(details[@"domainCode"]) isEqualToString:@"STALE_PLAN"] ? @"PartnerSub_PlanChanged" : @"PartnerSub_SubscriptionChanged");
    }
    if (error.code == FIRFunctionsErrorCodeInvalidArgument) return kLang(@"PartnerSub_InvalidCommand");
    // Exact, allowlisted messages from the current Infra contract; arbitrary
    // server text is never displayed as localized product copy.
    if (error.code == FIRFunctionsErrorCodeFailedPrecondition) {
        NSString *message = error.localizedDescription;
        if ([message isEqualToString:@"Partner account is not active."]) return kLang(@"PartnerSub_AccountIneligible");
        if ([message isEqualToString:@"Provider approval is required."]) return kLang(@"PartnerSub_ApprovalRequired");
        if ([message isEqualToString:@"Provider plan is unavailable."] ||
            [message isEqualToString:@"Provider plan pricing is invalid."] ||
            [message isEqualToString:@"Select an active provider plan."]) return kLang(@"PartnerSub_PlanUnavailable");
        if ([message isEqualToString:@"A plan change must retain currency and billing interval. Create a new term after cancellation to change them."]) return kLang(@"PartnerSub_PlanTermsMismatch");
    }
    return kLang(@"PartnerSub_CommandRejected");
}

static NSString *PPSSubEligibilityFailure(NSDictionary *partner) {
    NSString *eligibility = PPSSubString(partner[@"subscriptionEligibility"]);
    if ([eligibility isEqualToString:@"account_ineligible"]) return kLang(@"PartnerSub_AccountIneligible");
    if ([eligibility isEqualToString:@"approval_required"]) return kLang(@"PartnerSub_ApprovalRequired");
    if ([eligibility isEqualToString:@"account_unavailable"]) return kLang(@"PartnerSub_PartnerUnavailable");
    return @"";
}

static BOOL PPSSubReadAccessDenied(NSError *error) {
    return [error.domain isEqualToString:FIRFunctionsErrorDomain] &&
        (error.code == FIRFunctionsErrorCodePermissionDenied || error.code == FIRFunctionsErrorCodeUnauthenticated);
}

static NSString *PPSSubReadFailure(NSError *error, BOOL hasRetainedRecords) {
    if ([error.domain isEqualToString:FIRFunctionsErrorDomain]) {
        if (error.code == FIRFunctionsErrorCodePermissionDenied) return kLang(@"PartnerSub_Permission");
        if (error.code == FIRFunctionsErrorCodeUnauthenticated) return kLang(@"PartnerSub_SessionEnded");
        if ([@[@(FIRFunctionsErrorCodeInternal), @(FIRFunctionsErrorCodeUnavailable),
               @(FIRFunctionsErrorCodeDeadlineExceeded), @(FIRFunctionsErrorCodeResourceExhausted)] containsObject:@(error.code)]) {
            return hasRetainedRecords ? kLang(@"PartnerSub_LoadFailed") : kLang(@"PartnerSub_ServiceUnavailable");
        }
    }
    if ([error.domain isEqualToString:NSURLErrorDomain] &&
        (error.code == NSURLErrorNotConnectedToInternet || error.code == NSURLErrorNetworkConnectionLost)) return kLang(@"PartnerSub_Offline");
    return hasRetainedRecords ? kLang(@"PartnerSub_LoadFailed") : kLang(@"PartnerSub_InitialLoadFailed");
}

@interface PPSSubscriptionSearchField : UISearchTextField
@end
@implementation PPSSubscriptionSearchField
- (CGSize)intrinsicContentSize {
    CGSize size = [super intrinsicContentSize];
    size.height = MAX(44, MAX(size.height, ceil(self.font.lineHeight + 16)));
    return size;
}
@end

@interface PPSSubscriptionCell : UITableViewCell
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UILabel *stateLabel;
@property (nonatomic, strong) UILabel *requestLabel;
@end
@implementation PPSSubscriptionCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if ((self = [super initWithStyle:style reuseIdentifier:identifier])) {
        self.backgroundColor = PPProviderSurfaceColor();
        self.nameLabel = PPSSubLabel(UIFontTextStyleHeadline, YES);
        self.summaryLabel = PPSSubLabel(UIFontTextStyleSubheadline, NO); self.summaryLabel.textColor = PPProviderSecondaryTextColor();
        self.stateLabel = PPSubscriptionLabel(UIFontTextStyleFootnote, 14, NO);
        self.stateLabel.textColor = PPProviderSecondaryTextColor();
        self.requestLabel = PPSubscriptionLabel(UIFontTextStyleSubheadline, 15, YES);
        self.requestLabel.textColor = PPProviderBrandColor();
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.nameLabel, self.summaryLabel, self.stateLabel, self.requestLabel]];
        stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 4; stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:15],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-15],
            [stack.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [stack.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor]]];
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } return self;
}
@end

@interface PPSSubscriptionDetailController ()
@property (nonatomic, strong) NSDictionary *partner;
@property (nonatomic, strong) NSArray *plans;
@property (nonatomic, strong) NSArray *history;
@property (nonatomic, strong) NSDictionary *pendingCommand;
@property (nonatomic, copy) NSDictionary *subscriptionRequest;
@property (nonatomic, copy) NSString *reviewingRequestID;
@property (nonatomic, assign) BOOL canManage;
@property (nonatomic, assign) BOOL canManageCommission;
@property (nonatomic, assign) BOOL canRecordPayments;
@property (nonatomic, copy) NSArray<NSDictionary *> *invoices;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL hasCurrentDossier;
@property (nonatomic, assign) BOOL submitting;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, strong) NSString *statusMessage;
@end

@interface PPProviderRefreshPillButton : UIButton
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIImageView *iconImageView;
@property (nonatomic, strong) UILabel *titleLabelCustom;
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, assign) BOOL isLoading;
- (void)updateWithTitle:(NSString *)title
               iconName:(NSString *)iconName
              tintColor:(UIColor *)tintColor
        backgroundColor:(UIColor *)bgColor
              isLoading:(BOOL)isLoading;
- (void)updateColors;
@end

@implementation PPProviderRefreshPillButton

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    self.layer.cornerRadius = 24.0;
    self.layer.masksToBounds = NO;
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.06;
    self.layer.shadowOffset = CGSizeMake(0, 3);
    self.layer.shadowRadius = 8.0;
    self.layer.borderWidth = 1.0;
    self.layer.borderColor = [UIColor ppSurfaceBorder].CGColor;
    self.backgroundColor = PPProviderRaisedSurfaceColor();
    
    self.iconImageView = [[UIImageView alloc] init];
    self.iconImageView.contentMode = UIViewContentModeScaleAspectFit;
    self.iconImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.iconImageView.widthAnchor constraintEqualToConstant:16],
        [self.iconImageView.heightAnchor constraintEqualToConstant:16]
    ]];
    
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    
    self.titleLabelCustom = [UILabel new];
    self.titleLabelCustom.font = [Styling fontBold:15];
    self.titleLabelCustom.adjustsFontForContentSizeCategory = YES;
    self.titleLabelCustom.textAlignment = NSTextAlignmentCenter;
    self.titleLabelCustom.translatesAutoresizingMaskIntoConstraints = NO;
    
    self.contentStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.iconImageView, self.spinner, self.titleLabelCustom]];
    self.contentStack.axis = UILayoutConstraintAxisHorizontal;
    self.contentStack.spacing = 8;
    self.contentStack.alignment = UIStackViewAlignmentCenter;
    self.contentStack.userInteractionEnabled = NO;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentStack.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    
    [self addSubview:self.contentStack];
    [NSLayoutConstraint activateConstraints:@[
        [self.contentStack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.contentStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.contentStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:22],
        [self.contentStack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-22]
    ]];
    
    [self addTarget:self action:@selector(touchDownAnimation) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(touchUpAnimation) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
}

- (void)touchDownAnimation {
    if (UIAccessibilityIsReduceMotionEnabled()) { self.alpha = 0.88; return; }
    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.transform = CGAffineTransformMakeScale(0.96, 0.96);
        self.alpha = 0.88;
    } completion:nil];
}

- (void)touchUpAnimation {
    if (UIAccessibilityIsReduceMotionEnabled()) { self.transform = CGAffineTransformIdentity; self.alpha = 1; return; }
    [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.5 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.transform = CGAffineTransformIdentity;
        self.alpha = 1.0;
    } completion:nil];
}

- (void)updateWithTitle:(NSString *)title
               iconName:(NSString *)iconName
              tintColor:(UIColor *)tintColor
        backgroundColor:(UIColor *)bgColor
              isLoading:(BOOL)isLoading {
    self.isLoading = isLoading;
    self.titleLabelCustom.text = title;
    self.titleLabelCustom.textColor = tintColor;
    self.backgroundColor = bgColor ?: PPProviderRaisedSurfaceColor();
    self.layer.borderColor = [tintColor colorWithAlphaComponent:0.22].CGColor;
    
    if (isLoading) {
        self.iconImageView.hidden = YES;
        [self.spinner startAnimating];
        self.spinner.color = tintColor;
    } else {
        [self.spinner stopAnimating];
        self.iconImageView.hidden = NO;
        if (iconName.length) {
            UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
            self.iconImageView.image = [[UIImage systemImageNamed:iconName withConfiguration:config] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            self.iconImageView.tintColor = tintColor;
        } else {
            self.iconImageView.image = nil;
        }
    }
}

- (void)updateColors {
    self.layer.borderColor = self.titleLabelCustom.textColor ? [self.titleLabelCustom.textColor colorWithAlphaComponent:0.22].CGColor : [UIColor ppSurfaceBorder].CGColor;
}

- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    [super setTitle:title forState:state];
    if (state == UIControlStateNormal && title.length) {
        self.titleLabelCustom.text = title;
    }
}

@end

@interface PPProviderTableFooterView : UIView
@property (nonatomic, strong) UIView *badgePill;
@property (nonatomic, strong) UIView *statusDot;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) PPProviderRefreshPillButton *refreshButton;
- (void)updateWithTitle:(NSString *)title
               iconName:(NSString *)iconName
              tintColor:(UIColor *)tintColor
        backgroundColor:(UIColor *)bgColor
              isLoading:(BOOL)isLoading
               infoText:(nullable NSString *)infoText
             isSuccess:(BOOL)isSuccess;
- (void)updateColors;
@end

@implementation PPProviderTableFooterView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    self.backgroundColor = UIColor.clearColor;
    self.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    
    self.badgePill = [UIView new];
    self.badgePill.backgroundColor = [PPProviderSurfaceColor() colorWithAlphaComponent:0.85];
    self.badgePill.layer.cornerRadius = 12;
    self.badgePill.layer.borderWidth = 0.5;
    self.badgePill.layer.borderColor = [UIColor ppSurfaceBorder].CGColor;
    self.badgePill.translatesAutoresizingMaskIntoConstraints = NO;
    
    self.statusDot = [UIView new];
    self.statusDot.layer.cornerRadius = 3.5;
    self.statusDot.backgroundColor = [UIColor ppSuccess];
    self.statusDot.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.statusDot.widthAnchor constraintEqualToConstant:7],
        [self.statusDot.heightAnchor constraintEqualToConstant:7]
    ]];
    
    self.badgeLabel = [UILabel new];
    self.badgeLabel.font = [Styling fontRegular:12];
    self.badgeLabel.textColor = PPProviderSecondaryTextColor();
    self.badgeLabel.textAlignment = NSTextAlignmentCenter;
    self.badgeLabel.adjustsFontForContentSizeCategory = YES;
    self.badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    
    UIStackView *badgeStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.statusDot, self.badgeLabel]];
    badgeStack.axis = UILayoutConstraintAxisHorizontal;
    badgeStack.spacing = 6;
    badgeStack.alignment = UIStackViewAlignmentCenter;
    badgeStack.translatesAutoresizingMaskIntoConstraints = NO;
    badgeStack.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    [self.badgePill addSubview:badgeStack];
    
    [NSLayoutConstraint activateConstraints:@[
        [badgeStack.topAnchor constraintEqualToAnchor:self.badgePill.topAnchor constant:4],
        [badgeStack.bottomAnchor constraintEqualToAnchor:self.badgePill.bottomAnchor constant:-4],
        [badgeStack.leadingAnchor constraintEqualToAnchor:self.badgePill.leadingAnchor constant:10],
        [badgeStack.trailingAnchor constraintEqualToAnchor:self.badgePill.trailingAnchor constant:-10]
    ]];
    
    self.refreshButton = [[PPProviderRefreshPillButton alloc] init];
    self.refreshButton.translatesAutoresizingMaskIntoConstraints = NO;
    
    [self addSubview:self.badgePill];
    [self addSubview:self.refreshButton];
    
    [NSLayoutConstraint activateConstraints:@[
        [self.badgePill.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
        [self.badgePill.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        
        [self.refreshButton.topAnchor constraintEqualToAnchor:self.badgePill.bottomAnchor constant:10],
        [self.refreshButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.refreshButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24],
        [self.refreshButton.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-24],
        [self.refreshButton.heightAnchor constraintEqualToConstant:48],
        [self.bottomAnchor constraintEqualToAnchor:self.refreshButton.bottomAnchor constant:28]
    ]];
}

- (void)updateWithTitle:(NSString *)title
               iconName:(NSString *)iconName
              tintColor:(UIColor *)tintColor
        backgroundColor:(UIColor *)bgColor
              isLoading:(BOOL)isLoading
               infoText:(nullable NSString *)infoText
             isSuccess:(BOOL)isSuccess {
    if (infoText.length) {
        self.badgePill.hidden = NO;
        self.badgeLabel.text = infoText;
        self.statusDot.backgroundColor = isSuccess ? [UIColor ppSuccess] : (isLoading ? PPProviderBrandColor() : [UIColor ppTextSecondary]);
    } else {
        self.badgePill.hidden = YES;
        self.badgeLabel.text = nil;
    }
    [self.refreshButton updateWithTitle:title iconName:iconName tintColor:tintColor backgroundColor:bgColor isLoading:isLoading];
    [self setNeedsLayout];
}

- (void)updateColors {
    self.badgePill.layer.borderColor = [UIColor ppSurfaceBorder].CGColor;
    [self.refreshButton updateColors];
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGFloat badgeHeight = self.badgePill.hidden ? 0 : 28;
    CGFloat spacing = self.badgePill.hidden ? 0 : 10;
    CGFloat buttonHeight = 48;
    CGFloat total = 14 + badgeHeight + spacing + buttonHeight + 28;
    return CGSizeMake(size.width, total);
}
@end

@interface PPProviderSubscriptionsViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *registerHeader;
@property (nonatomic, strong) UISearchTextField *searchField;
@property (nonatomic, strong) UIView *searchSurface;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) PPProviderTableFooterView *footerView;
@property (nonatomic, strong) UIButton *pageButton;
@property (nonatomic, strong) UIButton *filterButton;
@property (nonatomic, strong) UIImageView *filterChevronView;
@property (nonatomic, strong) UIScrollView *statusRailScrollView;
@property (nonatomic, strong) UIStackView *statusRailStackView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *statusCapsuleButtons;
@property (nonatomic, strong) NSLayoutConstraint *statusRailHeight;
@property (nonatomic, strong) NSArray<NSDictionary *> *partners;
@property (nonatomic, strong) NSArray<NSDictionary *> *visiblePartners;
@property (nonatomic, strong) NSString *nextCursor;
@property (nonatomic, strong) NSString *filter;
@property (nonatomic, strong) NSString *actorUID;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL hasLoaded;
@property (nonatomic, strong) NSError *loadError;
@property (nonatomic, copy) NSString *failedCursor;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, copy) NSString *selectedProfileID;
@property (nonatomic, copy) NSString *typeFilter;
@property (nonatomic, assign) NSUInteger searchEpoch;
@end

@implementation PPProviderSubscriptionsViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceActive:) name:@"PPProviderSubscriptionChanged" object:nil];
    self.partners = @[]; self.visiblePartners = @[]; self.filter = @"all";
    self.actorUID = [FIRAuth auth].currentUser.uid ?: @"";
    self.view.backgroundColor = PPProviderCanvasColor(); self.view.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    UILabel *title = PPSSubLabel(UIFontTextStyleTitle2, YES); title.text = kLang(@"PartnerSub_Title");
    title.accessibilityTraits |= UIAccessibilityTraitHeader;
    self.filterButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.filterButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.filterButton.accessibilityLabel = kLang(@"PartnerSub_StatusFilter");
    [self.filterButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.filterButton addTarget:self action:@selector(chooseFilter) forControlEvents:UIControlEventTouchUpInside];
    
    self.filterChevronView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]]];
    self.filterChevronView.translatesAutoresizingMaskIntoConstraints = NO;
    self.filterChevronView.tintColor = PPProviderBrandColor();
    self.filterChevronView.contentMode = UIViewContentModeCenter;
    self.filterChevronView.isAccessibilityElement = NO;
    [self.filterButton addSubview:self.filterChevronView];
    [NSLayoutConstraint activateConstraints:@[
        [self.filterChevronView.trailingAnchor constraintEqualToAnchor:self.filterButton.trailingAnchor constant:-12],
        [self.filterChevronView.centerYAnchor constraintEqualToAnchor:self.filterButton.centerYAnchor],
        [self.filterChevronView.widthAnchor constraintEqualToConstant:14],
        [self.filterChevronView.heightAnchor constraintEqualToConstant:14]
    ]];

    self.statusCapsuleButtons = [NSMutableArray array];
    self.statusRailScrollView = [UIScrollView new];
    self.statusRailScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusRailScrollView.showsHorizontalScrollIndicator = NO;
    self.statusRailScrollView.showsVerticalScrollIndicator = NO;
    self.statusRailScrollView.clipsToBounds = NO;
    self.statusRailScrollView.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    self.statusRailHeight = [self.statusRailScrollView.heightAnchor constraintEqualToConstant:44];
    self.statusRailHeight.active = YES;

    self.statusRailStackView = [UIStackView new];
    self.statusRailStackView.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusRailStackView.axis = UILayoutConstraintAxisHorizontal;
    self.statusRailStackView.spacing = 8;
    self.statusRailStackView.alignment = UIStackViewAlignmentCenter;
    self.statusRailStackView.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    [self.statusRailScrollView addSubview:self.statusRailStackView];

    [NSLayoutConstraint activateConstraints:@[
        [self.statusRailStackView.leadingAnchor constraintEqualToAnchor:self.statusRailScrollView.contentLayoutGuide.leadingAnchor],
        [self.statusRailStackView.trailingAnchor constraintEqualToAnchor:self.statusRailScrollView.contentLayoutGuide.trailingAnchor],
        [self.statusRailStackView.topAnchor constraintEqualToAnchor:self.statusRailScrollView.contentLayoutGuide.topAnchor],
        [self.statusRailStackView.bottomAnchor constraintEqualToAnchor:self.statusRailScrollView.contentLayoutGuide.bottomAnchor],
        [self.statusRailStackView.heightAnchor constraintEqualToAnchor:self.statusRailScrollView.frameLayoutGuide.heightAnchor]
    ]];

    NSArray<NSString *> *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
    for (NSString *status in statuses) {
        UIButton *capsule = [self createCapsuleButtonForStatus:status];
        [self.statusCapsuleButtons addObject:capsule];
        [self.statusRailStackView addArrangedSubview:capsule];
    }
    self.searchSurface = [UIView new]; self.searchSurface.layer.cornerRadius = 14;
    self.searchSurface.backgroundColor = PPProviderSurfaceColor();
    self.searchField = [PPSSubscriptionSearchField new]; self.searchField.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchField.delegate = self; self.searchField.borderStyle = UITextBorderStyleNone;
    self.searchField.backgroundColor = UIColor.clearColor; self.searchField.textColor = PPProviderPrimaryTextColor();
    self.searchField.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[Styling fontRegular:17]];
    self.searchField.adjustsFontForContentSizeCategory = YES;
    self.searchField.placeholder = kLang(@"PartnerSub_Search"); self.searchField.accessibilityLabel = kLang(@"PartnerSub_Search");
    self.searchField.accessibilityHint = kLang(@"PartnerSub_SearchHint");
    self.searchField.textAlignment = Language.alignmentForCurrentLanguage; self.searchField.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    self.searchField.autocorrectionType = UITextAutocorrectionTypeNo; self.searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchField.spellCheckingType = UITextSpellCheckingTypeNo; self.searchField.returnKeyType = UIReturnKeySearch;
    self.searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    UIImageView *magnifier = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]];
    magnifier.frame = CGRectMake(0, 0, 32, 44); magnifier.contentMode = UIViewContentModeCenter;
    magnifier.tintColor = PPProviderSecondaryTextColor(); magnifier.isAccessibilityElement = NO;
    self.searchField.leftView = magnifier; self.searchField.leftViewMode = UITextFieldViewModeAlways;
    [self.searchField addTarget:self action:@selector(searchTextChanged:) forControlEvents:UIControlEventEditingChanged];
    [self.searchField addTarget:self action:@selector(updateSearchAppearance) forControlEvents:UIControlEventEditingDidBegin | UIControlEventEditingDidEnd];
    [self.searchSurface addSubview:self.searchField];
    [NSLayoutConstraint activateConstraints:@[[self.searchField.leadingAnchor constraintEqualToAnchor:self.searchSurface.leadingAnchor constant:12],
        [self.searchField.trailingAnchor constraintEqualToAnchor:self.searchSurface.trailingAnchor constant:-12],
        [self.searchField.topAnchor constraintEqualToAnchor:self.searchSurface.topAnchor constant:6],
        [self.searchField.bottomAnchor constraintEqualToAnchor:self.searchSurface.bottomAnchor constant:-6],
        [self.searchSurface.heightAnchor constraintGreaterThanOrEqualToConstant:56]]];
    self.messageLabel = PPSSubLabel(UIFontTextStyleFootnote, NO); self.messageLabel.textColor = PPProviderSecondaryTextColor();
    self.loadingIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.loadingIndicator.hidesWhenStopped = YES; self.loadingIndicator.accessibilityElementsHidden = YES;
    UIStackView *statusInfoStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.loadingIndicator, self.messageLabel]];
    statusInfoStack.axis = UILayoutConstraintAxisHorizontal; statusInfoStack.spacing = 6; statusInfoStack.alignment = UIStackViewAlignmentCenter;
    self.filterButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[title, self.searchSurface, self.filterButton, self.statusRailScrollView, statusInfoStack]];
    header.axis = UILayoutConstraintAxisVertical; header.spacing = 8; header.translatesAutoresizingMaskIntoConstraints = NO;
    [header setCustomSpacing:14 afterView:title]; [header setCustomSpacing:12 afterView:self.statusRailScrollView];
    self.registerHeader = [UIView new];
    [self.registerHeader addSubview:header];
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain]; self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = PPProviderCanvasColor(); self.tableView.dataSource = self; self.tableView.delegate = self;
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 130;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.tableView registerClass:PPSSubscriptionCell.class forCellReuseIdentifier:@"subscription"];
    self.tableView.refreshControl = [UIRefreshControl new]; [self.tableView.refreshControl addTarget:self action:@selector(reloadPage) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.tableView];
    self.tableView.tableHeaderView = self.registerHeader;
    self.footerView = [[PPProviderTableFooterView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 116)];
    self.pageButton = self.footerView.refreshButton;
    [self.pageButton addTarget:self action:@selector(loadMore) forControlEvents:UIControlEventTouchUpInside];
    self.tableView.tableFooterView = self.footerView;
    [NSLayoutConstraint activateConstraints:@[[header.topAnchor constraintEqualToAnchor:self.registerHeader.topAnchor constant:12],
        [header.leadingAnchor constraintEqualToAnchor:self.registerHeader.leadingAnchor constant:20], [header.trailingAnchor constraintEqualToAnchor:self.registerHeader.trailingAnchor constant:-20],
        [header.bottomAnchor constraintEqualToAnchor:self.registerHeader.bottomAnchor constant:-12],
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor], [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor]]];
    [self updateSearchAppearance]; [self applyFilter]; [self reloadPage];
}
- (void)updateSearchAppearance {
    self.searchSurface.layer.borderWidth = self.searchField.isFirstResponder ? 1.5 : 1;
    self.searchSurface.layer.borderColor = (self.searchField.isFirstResponder ? PPProviderBrandColor() : [UIColor ppSurfaceBorder]).CGColor;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateSearchAppearance];
    [self.footerView updateColors];
    [self updateFilterButtonAppearance];
    [self updateStatusRailSelection];
    [self.view setNeedsLayout];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews]; CGFloat width = self.tableView.bounds.size.width; if (width <= 0) return;
    CGFloat height = [self.registerHeader systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
    if (fabs(self.registerHeader.frame.size.height - height) > 0.5 || self.registerHeader.frame.size.width != width) {
        self.registerHeader.frame = CGRectMake(0, 0, width, height); self.tableView.tableHeaderView = self.registerHeader;
    }
    CGFloat footerHeight = [self.footerView sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
    if (self.footerView.frame.size.width != width || fabs(self.footerView.frame.size.height - footerHeight) > 0.5) {
        self.footerView.frame = CGRectMake(0, 0, width, footerHeight); self.tableView.tableFooterView = self.footerView;
    }
}
- (BOOL)canRead {
    PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
    return [self.actorUID isEqualToString:[FIRAuth auth].currentUser.uid] && staff.isActive && staff.hasGlobalScope &&
        [staff hasAnyPermission:@[kStaffPermProvidersView, kStaffPermProvidersManage]];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSelectedProfile];
    if (!self.loading && !self.hasLoaded && !self.loadError) [self reloadPage];
    [self updateFetchState];
}
- (void)workspaceActive:(NSNotification *)note {
    if (self.viewIfLoaded.window && !self.presentedViewController && !self.loading && self.hasLoaded) [self reloadPage];
}
- (void)refreshSelectedProfile {
    if (![self canRead]) { [self reloadPage]; return; }
    if (self.loading || !self.selectedProfileID.length) return;
    NSString *profileID = self.selectedProfileID; self.selectedProfileID = nil; NSUInteger generation = ++self.generation;
    self.loading = YES; self.loadError = nil; [self updateFetchState];
    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] fetchSubscriptionWorkspace:@{@"profileId":profileID} shouldContinue:^BOOL{
        return weakSelf && generation == weakSelf.generation;
    } completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf; if (!self || generation != self.generation) return;
        self.loading = NO;
        if (![self canRead]) { self.partners = @[]; [self applyFilter]; return; }
        if (error) { self.loadError = error; self.failedCursor = nil; if (PPSSubReadAccessDenied(error)) { self.partners = @[]; self.nextCursor = nil; [self applyFilter]; } else [self updateFetchState]; return; }
        NSDictionary *partner = PPSSubDict(result[@"partner"]); if (!partner.count) { [self updateFetchState]; return; }
        NSMutableArray *retained = self.partners.mutableCopy;
        for (NSUInteger index = 0; index < retained.count; index++) if ([PPSSubString(retained[index][@"profileId"]) isEqualToString:profileID]) { retained[index] = partner; break; }
        self.partners = retained; CGPoint offset = self.tableView.contentOffset; [self applyFilter]; [self.tableView setContentOffset:offset animated:NO];
    }];
}
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; self.generation++; self.loading = NO; }
- (void)reloadPage { if (!self.loading) [self fetchAfter:nil]; }
- (void)loadMore {
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    if (!self.loading) [self fetchAfter:self.loadError ? self.failedCursor : self.nextCursor];
}
- (void)fetchAfter:(NSString *)cursor {
    if (![self canRead]) { self.partners = @[]; [self applyFilter]; [self.tableView.refreshControl endRefreshing]; return; }
    self.loading = YES; self.loadError = nil; [self updateFetchState]; NSUInteger generation = ++self.generation;
    NSMutableDictionary *query = [(cursor.length ? @{@"after":cursor, @"limit":@40} : @{@"limit":@40}) mutableCopy];
    if ([self.filter isEqualToString:@"requests"]) query[@"requestsOnly"] = @YES;
    else if ([self.filter isEqualToString:@"expiring"]) query[@"expiringWithinDays"] = @7;
    else if (![self.filter isEqualToString:@"all"]) query[@"status"] = self.filter;
    NSString *search = [self.searchField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (search.length) query[@"search"] = search;
    if (self.typeFilter.length) query[@"providerType"] = self.typeFilter;
    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] fetchSubscriptionWorkspace:query shouldContinue:^BOOL{
        return weakSelf && generation == weakSelf.generation;
    } completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf; if (!self || generation != self.generation) return;
        self.loading = NO; [self.tableView.refreshControl endRefreshing];
        if (![self canRead]) { self.partners = @[]; [self applyFilter]; return; }
        if (error) { self.loadError = error; self.failedCursor = [cursor copy]; if (PPSSubReadAccessDenied(error)) { self.partners = @[]; self.nextCursor = nil; self.failedCursor = nil; [self applyFilter]; } else [self updateFetchState]; return; }
        NSArray *page = PPSSubArray(result[@"partners"]); self.partners = cursor.length ? [self.partners arrayByAddingObjectsFromArray:page] : page;
        self.hasLoaded = YES; self.loadError = nil; self.failedCursor = nil;
        self.nextCursor = PPSSubString(result[@"nextCursor"]); [self applyFilter];
    }];
}
- (void)applyFilter {
    // The callable also searches normalized phones and profile IDs.
    self.visiblePartners = self.partners;
    [self updateFilterButtonAppearance];
    [self updateStatusRailSelection];
    [self.tableView reloadData];
    [self updateFetchState];
}

- (UIButton *)createCapsuleButtonForStatus:(NSString *)status {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    NSArray *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
    button.tag = [statuses indexOfObject:status];
    [button setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [button addTarget:self action:@selector(statusCapsuleTapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (NSUInteger)countForStatus:(NSString *)status {
    if ([status isEqualToString:self.filter]) return self.partners.count;
    NSUInteger count = 0;
    for (NSDictionary *p in self.partners) {
        if ([PPSSubString(p[@"status"]) isEqualToString:status] ||
            ([status isEqualToString:@"requests"] && [PPSSubDict(p[@"subscriptionRequest"])[@"status"] isEqualToString:@"pending"])) {
            count++;
        }
    }
    return count;
}

- (UIMenu *)buildFilterMenu API_AVAILABLE(ios(14.0)) {
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    NSArray<NSString *> *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
    __weak typeof(self) weakSelf = self;
    
    for (NSString *status in statuses) {
        NSUInteger count = [self countForStatus:status];
        NSString *title = PPSSubStatus(status);
        NSString *actionTitle = ![status isEqualToString:self.filter]
            ? title : [NSString stringWithFormat:@"%@  (%lu)", title, (unsigned long)count];
        UIImage *image = [UIImage systemImageNamed:PPSSubStatusSymbol(status)];
        
        UIAction *action = [UIAction actionWithTitle:actionTitle image:image identifier:nil handler:^(__kindof UIAction * _Nonnull act) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self selectFilter:status];
        }];
        
        action.state = [self.filter isEqualToString:status] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    
    NSMutableArray<UIMenuElement *> *types = [NSMutableArray array];
    for (NSString *value in @[@"", @"marketplace", @"pharmacy", @"vet", @"service", @"delivery_company", @"organization"]) {
        NSString *label = value.length ? PPProviderLocalizedType(value) : kLang(@"Fin_AllTypes");
        UIAction *item = [UIAction actionWithTitle:label image:nil identifier:nil handler:^(__kindof UIAction *action) {
            weakSelf.typeFilter = value;
            [weakSelf restartQuery];
        }];
        item.state = [(self.typeFilter ?: @"") isEqual:value] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [types addObject:item];
    }
    [actions insertObject:[UIMenu menuWithTitle:kLang(@"Fin_Type") children:types] atIndex:0];
    return [UIMenu menuWithTitle:kLang(@"PartnerSub_Filter") children:actions];
}

- (void)selectFilter:(NSString *)status {
    if ([self.filter isEqualToString:status]) return;
    UISelectionFeedbackGenerator *generator = [[UISelectionFeedbackGenerator alloc] init];
    [generator prepare];
    [generator selectionChanged];
    self.filter = status;
    [self restartQuery];

    NSArray<NSString *> *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
    NSUInteger index = [statuses indexOfObject:status];
    if (index != NSNotFound && index < self.statusCapsuleButtons.count) {
        UIButton *btn = self.statusCapsuleButtons[index];
        [self.statusRailScrollView scrollRectToVisible:CGRectInset(btn.frame, -16, 0) animated:!UIAccessibilityIsReduceMotionEnabled()];
    }
}

- (void)statusCapsuleTapped:(UIButton *)sender {
    NSArray<NSString *> *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
    if (sender.tag < statuses.count) {
        NSString *status = statuses[sender.tag];
        [self selectFilter:status];
        [self.statusRailScrollView scrollRectToVisible:CGRectInset(sender.frame, -16, 0) animated:!UIAccessibilityIsReduceMotionEnabled()];
    }
}

- (void)updateFilterButtonAppearance {
    NSString *type = self.typeFilter.length ? PPProviderLocalizedType(self.typeFilter) : kLang(@"Fin_AllTypes");
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    UIFont *font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline] scaledFontForFont:[Styling fontBold:15]];
    config.attributedTitle = [[NSAttributedString alloc] initWithString:type attributes:@{NSFontAttributeName:font}];
    config.baseForegroundColor = self.typeFilter.length ? PPProviderBrandColor() : PPProviderPrimaryTextColor();
    config.titleLineBreakMode = NSLineBreakByWordWrapping;
    config.contentInsets = NSDirectionalEdgeInsetsMake(6, 0, 6, 36);
    self.filterButton.configuration = config;
    self.filterButton.titleLabel.numberOfLines = 0;
    self.filterChevronView.tintColor = PPProviderSecondaryTextColor();
    self.filterButton.accessibilityLabel = kLang(@"Fin_Type");
    self.filterButton.accessibilityValue = type;
    self.filterButton.showsMenuAsPrimaryAction = YES;
    self.filterButton.menu = [self buildFilterMenu];
}

- (void)updateStatusRailSelection {
    NSArray<NSString *> *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
    UIFontMetrics *metrics = [UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline];
    UIFont *regular = [metrics scaledFontForFont:[Styling fontRegular:15]];
    UIFont *bold = [metrics scaledFontForFont:[Styling fontBold:15]];
    self.statusRailHeight.constant = MAX(44, ceil(MAX(regular.lineHeight, bold.lineHeight)) + 18);
    for (NSUInteger i = 0; i < self.statusCapsuleButtons.count && i < statuses.count; i++) {
        UIButton *capsule = self.statusCapsuleButtons[i];
        BOOL selected = [self.filter isEqualToString:statuses[i]];
        NSString *title = PPSSubStatus(statuses[i]);
        capsule.selected = selected;
        UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
        config.contentInsets = NSDirectionalEdgeInsetsMake(6, 12, 6, 12);
        config.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName:selected ? bold : regular}];
        config.baseForegroundColor = selected ? PPProviderBrandColor() : PPProviderSecondaryTextColor();
        config.background.backgroundColor = selected ? [PPProviderBrandColor() colorWithAlphaComponent:0.10] : UIColor.clearColor;
        config.background.cornerRadius = 12;
        capsule.configuration = config;
        capsule.accessibilityLabel = title;
        capsule.accessibilityValue = selected ? [NSString stringWithFormat:@"%lu", (unsigned long)self.partners.count] : nil;
        capsule.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)chooseFilter {
    [self.searchField resignFirstResponder];
    if (@available(iOS 14.0, *)) {
        self.filterButton.menu = [self buildFilterMenu];
    } else {
        NSArray<NSString *> *statuses = @[@"all", @"requests", @"expiring", @"active", @"paused", @"expired", @"cancelled", @"unmanaged"];
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (NSString *status in statuses) [titles addObject:PPSSubStatus(status)];
        __weak typeof(self) weakSelf = self;
        [PPAlertHelper showOptionsIn:self title:kLang(@"PartnerSub_Filter") subtitle:nil
                            options:titles cancelTitle:kLang(@"Cancel") selection:^(NSUInteger index) {
            if (index < statuses.count) [weakSelf selectFilter:statuses[index]];
        }];
    }
}
- (void)updateFetchState {
    BOOL allowed = [self canRead];
    self.footerView.hidden = !allowed;
    self.pageButton.enabled = allowed && !self.loading;
    self.messageLabel.textColor = self.loadError ? [UIColor ppError] : PPProviderSecondaryTextColor();
    if (self.loading && allowed) [self.loadingIndicator startAnimating]; else [self.loadingIndicator stopAnimating];
    if (!allowed) self.messageLabel.text = kLang([self.actorUID isEqualToString:[FIRAuth auth].currentUser.uid] ? @"PartnerSub_Permission" : @"PartnerSub_SessionEnded");
    else if (self.loading || (!self.hasLoaded && !self.loadError)) self.messageLabel.text = kLang(@"PartnerSub_Loading");
    else if (self.loadError) self.messageLabel.text = PPSSubReadFailure(self.loadError, self.partners.count > 0);
    else {
        self.messageLabel.text = self.partners.count ? [NSString stringWithFormat:kLang(@"PartnerSub_LoadedCount"), (unsigned long)self.visiblePartners.count, (unsigned long)self.partners.count] : kLang(@"PartnerSub_Empty");
        if (self.partners.count && !self.visiblePartners.count) self.messageLabel.text = [NSString stringWithFormat:@"%@\n%@", kLang(@"PartnerSub_NoMatches"), self.messageLabel.text];
    }
    
    NSString *buttonTitle;
    NSString *iconName;
    UIColor *tintColor;
    NSString *infoText = nil;
    BOOL isSuccess = NO;
    
    if (self.loadError) {
        buttonTitle = kLang(@"PartnerSub_Retry");
        iconName = @"exclamationmark.arrow.triangle.2.circlepath";
        tintColor = [UIColor ppWarning];
        infoText = PPSSubReadFailure(self.loadError, self.partners.count > 0);
    } else if (self.loading) {
        buttonTitle = kLang(@"PartnerSub_Refreshing");
        iconName = @"arrow.clockwise";
        tintColor = PPProviderBrandColor();
    } else if (self.nextCursor.length) {
        buttonTitle = kLang(@"PartnerSub_LoadMore");
        iconName = @"arrow.down.circle.fill";
        tintColor = PPProviderBrandColor();
        infoText = [NSString stringWithFormat:kLang(@"PartnerSub_LoadedCount"), (unsigned long)self.visiblePartners.count, (unsigned long)self.partners.count];
    } else {
        buttonTitle = kLang(@"PartnerSub_Refresh");
        iconName = @"arrow.clockwise";
        tintColor = PPProviderBrandColor();
        if (self.visiblePartners.count > 0) {
            infoText = [NSString stringWithFormat:kLang(@"PartnerSub_EndOfList"), (unsigned long)self.visiblePartners.count];
            isSuccess = YES;
        }
    }
    
    [self.footerView updateWithTitle:buttonTitle
                            iconName:iconName
                           tintColor:tintColor
                     backgroundColor:PPProviderRaisedSurfaceColor()
                           isLoading:self.loading
                            infoText:infoText
                           isSuccess:isSuccess];
    [self.view setNeedsLayout];
}

- (void)restartQuery {
    self.generation++;
    self.searchEpoch++;
    self.loading = NO;
    self.hasLoaded = NO;
    self.partners = @[];
    self.nextCursor = nil;
    self.failedCursor = nil;
    self.loadError = nil;
    [self applyFilter];
    [self reloadPage];
}
- (void)searchTextChanged:(UITextField *)field {
    NSUInteger epoch = ++self.searchEpoch;
    self.generation++;
    self.loading = NO;
    self.nextCursor = nil;
    self.partners = @[];
    [self applyFilter];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (epoch == weakSelf.searchEpoch && weakSelf.view.window) [weakSelf restartQuery];
    });
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField { [textField resignFirstResponder]; return YES; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.visiblePartners.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PPSSubscriptionCell *cell = [tableView dequeueReusableCellWithIdentifier:@"subscription" forIndexPath:indexPath]; NSDictionary *p = self.visiblePartners[indexPath.row];
    NSString *name = PPSSubString(p[@"displayName"]);
    cell.nameLabel.text = name.length ? name : PPSSubString(p[@"profileId"]);
    NSString *planName = PPProviderLocalizedText(PPSSubDict(p[@"planName"]), kLang(@"PartnerSub_NoPlan"));
    cell.summaryLabel.text = [NSString stringWithFormat:@"%@ · %@", PPProviderLocalizedType(p[@"providerType"]), PPSSubIsolate(planName)];
    NSDictionary *sub = PPSSubDict(p[@"subscription"]);
    NSString *state = PPSSubStatus(PPSSubString(p[@"status"]));
    cell.stateLabel.text = sub.count ? [NSString stringWithFormat:kLang(@"PartnerSub_StatusTerm"), state, PPSSubIsolate(PPSSubEndDate(sub))] : state;
    NSDictionary *request = PPSSubDict(p[@"subscriptionRequest"]);
    BOOL pending = [request[@"status"] isEqual:@"pending"];
    NSString *requested = PPProviderLocalizedText(PPSSubDict(request[@"planName"]), @"");
    cell.requestLabel.hidden = !pending;
    cell.requestLabel.text = pending ? kLang(@"PartnerReq_Pending") : nil;
    if (pending && requested.length && [@[@"create", @"change_plan"] containsObject:PPSSubString(request[@"commandAction"])]) {
        cell.requestLabel.text = [NSString stringWithFormat:@"%@ · %@", cell.requestLabel.text, PPSSubIsolate(requested)];
    }
    cell.accessibilityLabel = cell.nameLabel.text;
    NSMutableArray *details = [NSMutableArray arrayWithObjects:cell.summaryLabel.text, cell.stateLabel.text, nil];
    if (pending) [details addObject:cell.requestLabel.text];
    cell.accessibilityValue = [details componentsJoinedByString:@", "];
    cell.accessibilityHint = kLang(@"PartnerSub_RegisterHint");
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (![self canRead] || self.presentedViewController || indexPath.row >= self.visiblePartners.count) return;
    [self.searchField resignFirstResponder];
    PPSSubscriptionDetailController *detail = [[PPSSubscriptionDetailController alloc] initWithStyle:UITableViewStylePlain];
    detail.profileID = self.visiblePartners[indexPath.row][@"profileId"]; detail.actorUID = self.actorUID;
    self.selectedProfileID = detail.profileID;
    __weak typeof(self) weakSelf = self;
    detail.didClose = ^{ [weakSelf refreshSelectedProfile]; };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:detail];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    navigation.presentationController.delegate = detail;
    if (@available(iOS 15.0, *)) navigation.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.largeDetent];
    [self presentViewController:navigation animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
@end

@interface PPSSubscriptionConfirmationController : UIViewController <UITextViewDelegate>
@property (nonatomic, strong) NSDictionary *partner;
@property (nonatomic, strong) NSDictionary *plan;
@property (nonatomic, strong) NSString *action;
@property (nonatomic, strong) UITextView *reasonView;
@property (nonatomic, strong) PPSubscriptionReasonView *reasonEditor;
@property (nonatomic, strong) UIButton *confirmButton;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UILabel *reasonGuidance;
@property (nonatomic, assign) BOOL confirming;
@property (nonatomic, strong) UITextField *partnerMessage;
@property (nonatomic, assign) BOOL canRecordPayments;
@property (nonatomic, strong) NSDecimalNumber *amountDue;
@property (nonatomic, copy) NSString *paymentCurrency;
@property (nonatomic, strong) UILabel *paymentGuidance;
@property (nonatomic, strong) UITextField *paymentReference;
@property (nonatomic, strong) UITextField *collectedAmount;
@property (nonatomic, copy) NSString *paymentMethod;
@property (copy) void (^onConfirm)(NSString *reason, NSDictionary *extra);
@end

static NSString *PPSSubRecordedDate(id value) {
    return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]) ? PPSSubDate(value) : kLang(@"PartnerSub_DateUnset");
}
static NSString *PPSSubPlanPrice(NSDictionary *plan) {
    BOOL percentage = [PPSSubString(plan[@"costType"]) isEqualToString:@"percentage"];
    id value = percentage ? plan[@"costValue"] : (plan[@"priceAmount"] ?: plan[@"costValue"]);
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID() ||
        !isfinite([value doubleValue]) || [value doubleValue] < 0 || (percentage && [value doubleValue] > 100)) return @"";
    if (percentage) return [NSString stringWithFormat:kLang(@"PartnerSub_Percentage"), [value doubleValue]];
    NSString *currency = PPSSubString(plan[@"currency"]);
    return currency.length ? PPProviderMoneyText([value doubleValue], currency) : @"";
}
static UIColor *PPSSubAgreementColor(NSString *state) {
    if ([state isEqualToString:@"active"]) return [UIColor ppSuccess];
    if ([state isEqualToString:@"paused"] || [state isEqualToString:@"expired"]) return [UIColor ppWarning];
    if ([state isEqualToString:@"unavailable"]) return [UIColor ppError];
    return PPProviderSecondaryTextColor();
}
static UILabel *PPSSubTermLabel(NSString *text, UIFontTextStyle style, CGFloat size, BOOL strong) {
    UILabel *label = PPSubscriptionLabel(style, size, strong);
    label.text = text;
    label.textColor = strong ? PPProviderPrimaryTextColor() : PPProviderSecondaryTextColor();
    label.hidden = !text.length;
    return label;
}

// Compare only the saved agreement and the exact terms being reviewed.
// Never substitute live catalogue terms for a historical snapshot.
static UIStackView *PPSSubTermColumn(NSDictionary *plan, NSString *name, BOOL proposed) {
    UILabel *heading = PPSSubTermLabel(kLang(proposed ? @"PartnerSub_SelectedPlan" : @"PartnerSub_CurrentPlan"), UIFontTextStyleFootnote, 13, NO);
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    if (proposed) heading.textColor = PPProviderBrandColor();
    UILabel *title = PPSSubTermLabel(name, UIFontTextStyleTitle3, 20, YES);
    NSString *interval = PPSSubString(plan[@"billingInterval"]);
    NSString *price = PPSSubPlanPrice(plan);
    UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[
        heading, title,
        PPSSubTermLabel(PPSSubIsolate(price), UIFontTextStyleBody, 17, YES),
        PPSSubTermLabel(interval.length ? PPProviderLocalizedBillingInterval(interval) : @"", UIFontTextStyleSubheadline, 15, NO)
    ]];
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 5;
    column.shouldGroupAccessibilityChildren = YES;
    id rate = plan[@"platformCommissionRate"];
    if ([rate isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)rate) != CFBooleanGetTypeID() &&
        isfinite([rate doubleValue]) && [rate doubleValue] >= 0 && [rate doubleValue] <= 100) {
        NSString *amount = [NSString stringWithFormat:@"%.2f%%", [rate doubleValue]];
        NSString *commission = [NSString stringWithFormat:@"%@ · %@", kLang(@"Providers_Plans_Commission_Tag"), PPSSubIsolate(amount)];
        [column addArrangedSubview:PPSSubTermLabel(commission, UIFontTextStyleFootnote, 13, NO)];
    }
    for (NSString *line in [PPFinanceNavigation accessLines:plan]) {
        [column addArrangedSubview:PPSSubTermLabel(line, UIFontTextStyleFootnote, 13, NO)];
    }
    return column;
}

@interface PPSSubscriptionTerms : UIStackView
- (instancetype)initWithPartner:(NSDictionary *)partner proposal:(NSDictionary *)proposal;
@end

@implementation PPSSubscriptionTerms
- (instancetype)initWithPartner:(NSDictionary *)partner proposal:(NSDictionary *)proposal {
    if ((self = [super initWithFrame:CGRectZero])) {
        NSDictionary *current = PPSSubDict(PPSSubDict(partner[@"subscription"])[@"planSnapshot"]);
        NSString *name = PPProviderLocalizedText(PPSSubDict(current[@"name"]), PPProviderLocalizedText(PPSSubDict(partner[@"planName"]), kLang(@"PartnerSub_NoPlan")));
        [self addArrangedSubview:PPSSubTermColumn(current, name, NO)];
        if (proposal.count) {
            NSString *next = PPProviderLocalizedText(PPSSubDict(proposal[@"name"]), PPSSubString(proposal[@"id"]));
            [self addArrangedSubview:PPSSubTermColumn(proposal, next.length ? next : kLang(@"Providers_NotAvailable"), YES)];
        }
        self.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
        self.spacing = 18;
        self.layoutMarginsRelativeArrangement = YES;
        self.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 16, 16, 16);
        self.backgroundColor = PPProviderSurfaceColor();
        self.layer.cornerRadius = 16;
        [self updateArrangement];
    }
    return self;
}
- (void)updateArrangement {
    BOOL stacked = self.arrangedSubviews.count < 2 ||
        UIContentSizeCategoryCompareToCategory(self.traitCollection.preferredContentSizeCategory, UIContentSizeCategoryExtraLarge) == NSOrderedDescending;
    self.axis = stacked ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.alignment = stacked ? UIStackViewAlignmentFill : UIStackViewAlignmentTop;
    self.distribution = stacked ? UIStackViewDistributionFill : UIStackViewDistributionFillEqually;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateArrangement];
}
@end

// The workspace already returns the latest commands in descending recorded order.
static UITableViewCell *PPSSubHistoryCell(NSDictionary *event, BOOL continues) {
    NSString *action = PPSSubAction(PPSSubString(event[@"action"]));
    NSString *date = PPSSubRecordedDate(event[@"createdAt"]);
    NSString *reason = [PPSSubString(event[@"reason"]) isEqualToString:@"term_expired"] ? kLang(@"PartnerSub_TermExpired") : PPSSubString(event[@"reason"]);
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[
        PPSSubTermLabel(date, UIFontTextStyleFootnote, 13, NO),
        PPSSubTermLabel(action, UIFontTextStyleHeadline, 17, YES),
        PPSSubTermLabel(reason, UIFontTextStyleSubheadline, 15, NO)
    ]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 4;
    UIView *track = [UIView new];
    [track.widthAnchor constraintEqualToConstant:12].active = YES;
    UIView *dot = [UIView new];
    dot.backgroundColor = PPProviderSecondaryTextColor();
    dot.layer.cornerRadius = 4;
    dot.translatesAutoresizingMaskIntoConstraints = NO;
    [track addSubview:dot];
    [NSLayoutConstraint activateConstraints:@[
        [dot.widthAnchor constraintEqualToConstant:8], [dot.heightAnchor constraintEqualToConstant:8],
        [dot.topAnchor constraintEqualToAnchor:track.topAnchor constant:5], [dot.centerXAnchor constraintEqualToAnchor:track.centerXAnchor]
    ]];
    if (continues) {
        UIView *stem = [UIView new]; stem.translatesAutoresizingMaskIntoConstraints = NO;
        stem.backgroundColor = [UIColor ppSurfaceBorder]; [track addSubview:stem];
        [NSLayoutConstraint activateConstraints:@[
            [stem.widthAnchor constraintEqualToConstant:1], [stem.centerXAnchor constraintEqualToAnchor:track.centerXAnchor],
            [stem.topAnchor constraintEqualToAnchor:dot.bottomAnchor constant:4], [stem.bottomAnchor constraintEqualToAnchor:track.bottomAnchor]
        ]];
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[track, content]];
    row.spacing = 12; row.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    UITableViewCell *cell = PPSubscriptionHostedCell(row);
    cell.isAccessibilityElement = YES;
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", date, action];
    cell.accessibilityValue = reason;
    return cell;
}
static NSString *PPSSubCommandSymbol(NSString *action) {
    NSDictionary *symbols = @{@"create":@"plus.circle", @"change_plan":@"arrow.triangle.swap", @"pause":@"pause.circle",
        @"activate":@"play.circle", @"renew":@"arrow.clockwise", @"cancel":@"xmark.circle", @"retry":@"arrow.clockwise.circle"};
    return symbols[action] ?: @"calendar";
}

// Rebuild the same organization intent after a lost response or relaunch.
// Audit notes and raw command bodies stay out of preferences.
static NSString *PPSOrganizationTermIntent(NSString *actor, NSDictionary *payload) {
    NSMutableDictionary *body = payload.mutableCopy;
    [body removeObjectForKey:@"idempotencyKey"];
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[actor, body] options:NSJSONWritingSortedKeys error:nil];
    if (!data.length) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *key = [NSMutableString stringWithString:@"org-"];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [key appendFormat:@"%02x", (unsigned int)digest[i]];
    return key.copy;
}

@implementation PPSSubscriptionDetailController
- (NSString *)draftKey { return [NSString stringWithFormat:@"PPPartnerSub.Pending.%@.%@", self.actorUID, self.profileID]; }
- (BOOL)canRead {
    PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
    return [self.actorUID isEqualToString:[FIRAuth auth].currentUser.uid] && [staff.uid isEqualToString:self.actorUID] && staff.isActive && staff.hasGlobalScope && [staff hasAnyPermission:@[kStaffPermProvidersView,kStaffPermProvidersManage]];
}
- (BOOL)mayWrite { return [self canRead] && [[PPStaffAuth shared].cachedCurrentStaff hasPermission:kStaffPermProvidersManage] && self.canManage; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = kLang(@"PartnerSub_DetailTitle"); self.tableView.backgroundColor = PPProviderCanvasColor();
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 96;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; self.tableView.sectionHeaderTopPadding = 0;
    self.tableView.estimatedSectionHeaderHeight = 44; self.tableView.estimatedSectionFooterHeight = 44;
    self.tableView.contentInset = UIEdgeInsetsMake(4, 0, 24, 0);
    self.view.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.refreshControl = [UIRefreshControl new]; [self.refreshControl addTarget:self action:@selector(loadDossier) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(loadDossier)];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dossierActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dossierActive:) name:@"PPProviderSubscriptionChanged" object:nil];
    self.pendingCommand = [[NSUserDefaults standardUserDefaults] dictionaryForKey:self.draftKey];
    [self loadDossier];
}
- (void)dossierActive:(NSNotification *)note {
    if (self.viewIfLoaded.window && !self.presentedViewController && !self.loading && !self.submitting) [self loadDossier];
}
- (UIButton *)recordButton:(NSString *)title accounting:(BOOL)accounting {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
    configuration.title = title;
    configuration.titleLineBreakMode = NSLineBreakByWordWrapping;
    configuration.image = [UIImage systemImageNamed:@"chevron.forward"];
    configuration.imagePlacement = NSDirectionalRectEdgeTrailing;
    configuration.imagePadding = 8;
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(8, 0, 8, 0);
    configuration.baseForegroundColor = PPProviderPrimaryTextColor();
    configuration.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleFootnote];
    configuration.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey,id> *(NSDictionary<NSAttributedStringKey,id> *attributes) {
        NSMutableDictionary *styled = attributes.mutableCopy;
        styled[NSFontAttributeName] = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[Styling fontRegular:17]];
        return styled;
    };
    button.configuration = configuration;
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    button.tag = accounting ? 1 : 0;
    button.enabled = !self.submitting && self.hasCurrentDossier;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [button addTarget:self action:@selector(showFinance:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (void)showFinance:(UIButton *)sender {
    if (![self canRead] || self.submitting || !self.hasCurrentDossier || self.presentedViewController) return;
    if (sender.tag == 1 && !PPProviderService.canViewAccounting) return;
    NSString *owner = PPSSubString(self.partner[@"userId"]);
    if (!owner.length || !self.profileID.length) return;
    UIViewController *target = sender.tag == 1 ?
        [PPFinanceNavigation accounting:owner profile:self.profileID] :
        [PPFinanceNavigation dossier:self.profileID];
    [self presentViewController:target animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
- (void)close {
    if (self.submitting) return;
    self.generation++; self.loading = NO;
    if (self.navigationController.viewControllers.firstObject != self && self.navigationController.topViewController == self) {
        [self.navigationController popViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled()];
        return;
    }
    void (^callback)(void) = self.didClose;
    [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:callback];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    self.generation++; self.loading = NO;
    if (self.didClose) self.didClose();
}
- (void)clearUnauthorizedDossier {
    self.partner = nil; self.plans = @[]; self.history = @[];
    self.subscriptionRequest = nil; self.reviewingRequestID = nil;
    self.canManage = NO; self.canManageCommission = NO; self.hasCurrentDossier = NO; self.canRecordPayments = NO; self.invoices = @[];
}
- (void)loadDossier {
    if (!self.profileID.length) {
        [self clearUnauthorizedDossier];
        self.statusMessage = kLang(@"PartnerSub_PartnerUnavailable");
        [self.tableView reloadData]; return;
    }
    if (self.loading || self.submitting) { [self.refreshControl endRefreshing]; return; }
    self.hasCurrentDossier = NO;
    if (![self canRead]) { [self clearUnauthorizedDossier]; self.statusMessage = kLang(@"PartnerSub_Permission"); [self.tableView reloadData]; return; }
    self.loading = YES; self.statusMessage = kLang(@"PartnerSub_Loading"); [self.tableView reloadData]; NSUInteger generation = ++self.generation;
    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] fetchSubscriptionWorkspace:@{@"profileId":self.profileID} shouldContinue:^BOOL{
        return weakSelf && generation == weakSelf.generation;
    } completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf; if (!self || generation != self.generation) return;
        self.loading = NO; [self.refreshControl endRefreshing];
        if (![self canRead]) { [self clearUnauthorizedDossier]; self.statusMessage = kLang(@"PartnerSub_Permission"); }
        else if (error) {
            if (PPSSubReadAccessDenied(error)) [self clearUnauthorizedDossier];
            self.statusMessage = PPSSubReadFailure(error, self.partner.count > 0);
        }
        else { self.partner = PPSSubDict(result[@"partner"]); self.plans = PPSSubArray(result[@"plans"]); self.subscriptionRequest = PPSSubDict(result[@"subscriptionRequest"]); self.history = PPSSubArray(result[@"history"]); self.hasCurrentDossier = YES;
            PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
            self.canManageCommission = [result[@"canManageCommission"] isEqual:@YES] && PPProviderService.canManagePartnerPayments;
            self.canRecordPayments = [result[@"canRecordPayments"] boolValue] && [staff hasPermission:kStaffPermPaymentsManage];
            self.invoices = [result[@"canViewInvoices"] boolValue] && [staff hasAnyPermission:@[kStaffPermPaymentsManage, kStaffPermPaymentsView]] ? PPSSubArray(result[@"invoices"]) : @[];
            self.canManage = [result[@"canManage"] boolValue]; self.statusMessage = self.pendingCommand ? kLang(@"PartnerSub_Uncertain") : kLang(@"PartnerSub_ManualTerms"); }
        [self.tableView reloadData];
    }];
}
- (BOOL)mayEditCommission {
    return self.canManageCommission && PPProviderService.canManagePartnerPayments && [self mayWrite] &&
           self.hasCurrentDossier && !self.loading && !self.submitting && !self.pendingCommand &&
           [PPSSubString(self.partner[@"profileId"]) isEqualToString:self.profileID];
}

- (void)editCommission {
    if (![self mayEditCommission] || self.presentedViewController) return;
    __weak typeof(self) weakSelf = self;
    UIViewController *editor = [PPFinanceNavigation commission:self.partner actor:self.actorUID refresh:^{
        [weakSelf loadDossier];
    }];
    if (!editor) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Fin_RulesTitle") subtitle:kLang(@"Fin_RulesUnavailable")];
        [self loadDossier];
        return;
    }
    editor.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:editor animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
- (NSDictionary *)matchingPlanForRequest:(NSDictionary *)request {
    NSString *planID = PPSSubString(request[@"planId"]);
    NSString *hash = PPSSubString(request[@"planHash"]);
    if (!planID.length || !hash.length) return nil;
    for (id option in self.plans) {
        NSDictionary *plan = PPSSubDict(option);
        if ([PPSSubString(plan[@"id"]) isEqualToString:planID] &&
            [PPSSubString(plan[@"planHash"]) isEqualToString:hash]) return plan;
    }
    return nil;
}
- (BOOL)requestTermsChanged {
    NSDictionary *request = self.subscriptionRequest;
    if (![request[@"status"] isEqual:@"pending"]) return NO;
    if (![request[@"expectedVersion"] isEqual:self.partner[@"version"]]) return YES;
    if ([request[@"commissionChanged"] isEqual:@YES]) return YES;
    NSString *action = PPSSubString(request[@"commandAction"]);
    BOOL needsPlan = [action isEqual:@"create"] || [action isEqual:@"change_plan"];
    return needsPlan && ![self matchingPlanForRequest:request];
}
- (NSArray *)actions {
    if (self.loading || ![self mayWrite]) return @[];
    if (self.pendingCommand) return @[@"retry"];
    NSMutableArray *actions = [(self.hasCurrentDossier ? PPSSubArray(self.partner[@"allowedActions"]) : @[]) mutableCopy];
    if (self.hasCurrentDossier && [self.subscriptionRequest[@"status"] isEqualToString:@"pending"]) {
        [actions insertObject:@"reject_request" atIndex:0];
        NSString *requestedAction = PPSSubString(self.subscriptionRequest[@"commandAction"]);
        if ([self.subscriptionRequest[@"expectedVersion"] isEqual:self.partner[@"version"]] && [actions containsObject:requestedAction]) {
            [actions insertObject:@"approve_request" atIndex:0];
        }
    }
    return actions;
}
- (BOOL)showsFetchNotice {
    return self.loading || self.submitting || self.pendingCommand || (self.statusMessage.length &&
        ![self.statusMessage isEqualToString:kLang(@"PartnerSub_ManualTerms")] && ![self.statusMessage isEqualToString:kLang(@"PartnerSub_Saved")]);
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.invoices.count ? 5 : 4; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return self.partner.count ? 1 + (self.showsFetchNotice ? 1 : 0) + (self.subscriptionRequest.count ? 2 : 0) : 1;
    if (section == 1) return self.partner.count ? (self.canManageCommission ? 5 : 4) : 0;
    if (section == 2) return self.actions.count ?: (self.partner.count && !self.loading ? 1 : 0);
    if (section == 4) return self.invoices.count;
    return self.history.count ?: (self.partner.count && !self.loading ? 1 : 0);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (![self tableView:tableView numberOfRowsInSection:section]) return nil;
    if (section == 4) return kLang(@"Fin_Invoices");
    if (section == 1) {
        BOOL comparing = [self.subscriptionRequest[@"status"] isEqual:@"pending"] && PPSSubDict(self.subscriptionRequest[@"planSnapshot"]).count;
        return kLang(comparing ? @"PartnerSub_ReviewChange" : @"PartnerSub_Terms");
    }
    return section == 2 ? kLang(@"PartnerSub_Actions") : section == 3 ? kLang(@"PartnerSub_History") : nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (!self.partner.count) return nil;
    if (section == 1) return kLang(@"PartnerSub_ManualTerms");
    if (section == 2) return [self mayWrite] ? kLang(@"PartnerSub_AccessNotice") : kLang(@"PartnerSub_ReadOnly");
    return nil;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *text = [self tableView:tableView titleForHeaderInSection:section];
    return text.length ? PPSubscriptionSectionText(text, YES) : nil;
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [self tableView:tableView titleForHeaderInSection:section].length ? UITableViewAutomaticDimension : 0.01;
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    NSString *text = [self tableView:tableView titleForFooterInSection:section];
    return text.length ? PPSubscriptionSectionText(text, NO) : nil;
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return [self tableView:tableView titleForFooterInSection:section].length ? UITableViewAutomaticDimension : 0.01;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *sub = PPSSubDict(self.partner[@"subscription"]);
    if (indexPath.section == 0) {
        if (self.partner.count && indexPath.row == 0) {
            NSString *state = PPSSubString(self.partner[@"status"]);
            NSString *name = PPSSubString(self.partner[@"displayName"]);
            UIView *identity = PPSubscriptionIdentity(name.length ? name : self.profileID, PPProviderLocalizedType(self.partner[@"providerType"]), PPSSubStatus(state), PPSSubAgreementColor(state));
            UIStackView *file = [[UIStackView alloc] initWithArrangedSubviews:@[identity]];
            file.axis = UILayoutConstraintAxisVertical;
            file.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
            if (PPSSubString(self.partner[@"userId"]).length && [self canRead]) {
                [file addArrangedSubview:[self recordButton:kLang(@"Fin_Documents") accounting:NO]];
                if (PPProviderService.canViewAccounting) [file addArrangedSubview:[self recordButton:kLang(@"Fin_Accounting") accounting:YES]];
                [file setCustomSpacing:12 afterView:identity];
            }
            return PPSubscriptionHostedCell(file);
        }
        NSInteger requestStart = 1 + (self.showsFetchNotice ? 1 : 0);
        if (self.partner.count && self.subscriptionRequest.count && indexPath.row >= requestStart) {
            if (indexPath.row == requestStart) {
                NSString *requestState = PPSSubString(self.subscriptionRequest[@"status"]);
                NSString *requestTitle = PPSSubKey(@"PartnerReq_Status_", requestState);
                NSString *requestedPlan = PPProviderLocalizedText(PPSSubDict(self.subscriptionRequest[@"planName"]), kLang(@"PartnerSub_NoPlan"));
                NSString *requestAction = PPSSubAction(PPSSubString(self.subscriptionRequest[@"commandAction"]));
                NSString *detail = [NSString stringWithFormat:@"%@ · %@", requestAction, PPSSubIsolate(requestedPlan)];
                if ([self.subscriptionRequest[@"submittedAt"] isKindOfClass:NSNumber.class]) {
                    detail = [detail stringByAppendingFormat:@"\n%@", PPSSubRecordedDate(self.subscriptionRequest[@"submittedAt"])];
                }
                if ([self requestTermsChanged]) {
                    detail = [detail stringByAppendingFormat:@"\n%@", kLang(@"PartnerReq_RefreshBeforeReview")];
                }
                return PPSubscriptionFactCell(requestTitle, detail, @"doc.text.magnifyingglass");
            }
            NSString *notes = PPSSubString(self.subscriptionRequest[@"notes"]);
            return PPSubscriptionFactCell(kLang(@"PartnerReq_Notes"), notes.length ? notes : kLang(@"PartnerReq_NoNotes"), @"text.bubble");
        }
        BOOL busy = self.loading || self.submitting;
        NSString *message = self.statusMessage ?: kLang(@"PartnerSub_Loading");
        if (!busy) message = [NSString stringWithFormat:@"%@\n%@", message, kLang(@"PartnerSub_PullToRefresh")];
        return PPSubscriptionHostedCell(PPSubscriptionNotice(message, busy ? @"arrow.clockwise" : @"exclamationmark.circle", !busy));
    }
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            NSDictionary *proposal = [self.subscriptionRequest[@"status"] isEqual:@"pending"] ? PPSSubDict(self.subscriptionRequest[@"planSnapshot"]) : @{};
            return PPSubscriptionHostedCell([[PPSSubscriptionTerms alloc] initWithPartner:self.partner proposal:proposal]);
        }
        if (indexPath.row == 4) {
            BOOL enabled = [self mayEditCommission];
            return PPSubscriptionActionCell(kLang(@"Fin_RulesTitle"), kLang(@"Fin_RulesSummary"), @"percent", NO, NO, enabled);
        }
        if (indexPath.row == 1) return PPSubscriptionFactCell(kLang(@"PartnerSub_TermStarts"), PPSSubRecordedDate(sub[@"startedAt"]), @"calendar");
        if (indexPath.row == 2) return PPSubscriptionFactCell(kLang(@"PartnerSub_TermEnds"), PPSSubEndDate(sub), @"calendar.badge.clock");
        return PPSubscriptionFactCell(kLang(@"PartnerSub_Operations"), PPSSubKey(@"PartnerSub_Op_", PPSSubString(self.partner[@"operationalStatus"])), @"shield");
    }
    if (indexPath.section == 2) {
        if (!self.actions.count) {
            NSString *reason = PPSSubEligibilityFailure(self.partner);
            if (!reason.length) reason = [self mayWrite] ? kLang(@"PartnerSub_AccessNotice") : kLang(@"PartnerSub_ReadOnly");
            UITableViewCell *cell = PPSubscriptionFactCell(kLang(@"PartnerSub_NoActions"), reason, @"lock");
            cell.userInteractionEnabled = NO; return cell;
        }
        NSArray *actions = self.actions;
        if (indexPath.row >= actions.count) return PPSubscriptionHostedCell(PPSubscriptionNotice(kLang(@"PartnerSub_ManagePermission"), @"lock", YES));
        NSString *action = actions[indexPath.row];
        BOOL approval = [action isEqual:@"approve_request"];
        BOOL stale = approval && [self requestTermsChanged];
        BOOL emphasized = (approval && !stale) || (actions.count == 1 && ([action isEqual:@"create"] || [action isEqual:@"retry"]));
        BOOL destructive = [action isEqual:@"cancel"] || [action isEqual:@"reject_request"];
        NSString *impact = stale ? kLang(@"PartnerReq_Changed") : PPSSubKey(@"PartnerSub_Impact_", action);
        return PPSubscriptionActionCell(PPSSubAction(action), impact, PPSSubCommandSymbol(action), destructive, emphasized, !self.submitting && !stale);
    }
    if (indexPath.section == 4) {
        NSDictionary *invoice = PPSSubDict(self.invoices[indexPath.row]);
        NSString *amount = PPProviderMoneyText([invoice[@"collectedAmount"] doubleValue], PPSSubString(invoice[@"currency"]));
        NSString *details = [NSString stringWithFormat:@"%@ · %@\n%@", PPSSubRecordedDate(invoice[@"createdAt"]),
            PPSSubKey(@"Fin_", PPSSubString(invoice[@"paymentMethod"])), PPSSubString(invoice[@"paymentReference"])];
        return PPSubscriptionFactCell(amount, details, @"doc.text");
    }
    if (!self.history.count) return PPSubscriptionFactCell(kLang(@"PartnerSub_EmptyHistory"), kLang(@"PartnerSub_EmptyHistoryHint"), @"clock.arrow.circlepath");
    return PPSSubHistoryCell(PPSSubDict(self.history[indexPath.row]), indexPath.row + 1 < self.history.count);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (indexPath.section == 1 && indexPath.row == 4) { [self editCommission]; return; }
    if (indexPath.section != 2 || indexPath.row >= self.actions.count || self.submitting || self.presentedViewController || ![self mayWrite]) return;
    NSString *action = self.actions[indexPath.row]; if ([action isEqualToString:@"retry"]) { [self sendPending]; return; }
    if ([action isEqualToString:@"approve_request"] || [action isEqualToString:@"reject_request"]) {
        NSDictionary *request = self.subscriptionRequest;
        NSString *requestedAction = PPSSubString(request[@"commandAction"]);
        NSDictionary *requestedPlan = nil;
        if ([action isEqualToString:@"approve_request"] && [self requestTermsChanged]) {
            [PPAlertHelper showWarningIn:self title:kLang(@"PartnerReq_Changed") subtitle:kLang(@"PartnerReq_RefreshBeforeReview")];
            return;
        }
        if ([action isEqualToString:@"approve_request"] && ![requestedAction isEqual:@"cancel"] && PPSSubString(request[@"planId"]).length) {
            requestedPlan = [self matchingPlanForRequest:request];
            if (!requestedPlan) { [PPAlertHelper showWarningIn:self title:kLang(@"PartnerReq_Changed") subtitle:kLang(@"PartnerReq_RefreshBeforeReview")]; return; }
        }
        if ([self.partner[@"providerType"] isEqual:@"organization"] &&
            ([requestedAction isEqual:@"create"] && [action isEqual:@"approve_request"] &&
             [self.partner[@"version"] integerValue] == 0 && ![requestedPlan[@"id"] isEqual:self.partner[@"planId"]])) {
            [PPAlertHelper showWarningIn:self title:kLang(@"PartnerReq_Changed") subtitle:kLang(@"PartnerReq_RefreshBeforeReview")];
            return;
        }
        self.reviewingRequestID = PPSSubString(request[@"requestId"]);
        [self confirmAction:[action isEqualToString:@"reject_request"] ? @"reject_request" : requestedAction plan:requestedPlan];
        return;
    }
    if ([action isEqualToString:@"create"] || [action isEqualToString:@"change_plan"]) {
        NSMutableArray<NSDictionary *> *choices = [NSMutableArray array];
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (NSDictionary *plan in self.plans) {
            if ([self.partner[@"providerType"] isEqual:@"organization"] &&
                (![plan[@"providerType"] isEqual:@"organization"] || ![plan[@"status"] isEqual:@"active"] ||
                 PPSSubString(plan[@"planHash"]).length != 64 ||
                 ([action isEqual:@"create"] && [self.partner[@"version"] integerValue] == 0 && ![plan[@"id"] isEqual:self.partner[@"planId"]]))) continue;
            if ([action isEqualToString:@"change_plan"] && [PPSSubString(plan[@"id"]) isEqualToString:PPSSubString(self.partner[@"planId"])]) continue;
            NSString *title = [NSString stringWithFormat:@"%@ · %@", PPProviderLocalizedText(PPSSubDict(plan[@"name"]), PPSSubString(plan[@"id"])), PPProviderLocalizedBillingInterval(plan[@"billingInterval"])];
            NSString *price = PPSSubPlanPrice(plan);
            if (price.length) title = [title stringByAppendingFormat:@" · %@", PPSSubIsolate(price)];
            [choices addObject:[plan copy]]; [titles addObject:title];
        }
        if (!choices.count) { [PPAlertHelper showInfoIn:self title:kLang(@"PartnerSub_ChoosePlan") subtitle:kLang(@"PartnerSub_NoPlans")]; return; }
        NSArray<NSDictionary *> *reviewedChoices = [choices copy];
        __weak typeof(self) weakSelf = self;
        [PPAlertHelper showOptionsIn:self title:kLang(@"PartnerSub_ChoosePlan") subtitle:kLang(@"PartnerSub_PlanChoiceHint")
                            options:titles cancelTitle:kLang(@"Cancel") selection:^(NSUInteger index) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || index >= reviewedChoices.count || ![self mayWrite] || self.submitting || self.pendingCommand || ![self.actions containsObject:action]) return;
            [self confirmAction:action plan:reviewedChoices[index]];
        }];
    } else [self confirmAction:action plan:nil];
}
- (void)confirmAction:(NSString *)action plan:(NSDictionary *)plan {
    NSDictionary *reviewedPartner = [self.partner copy]; NSDictionary *reviewedPlan = [plan copy];
    NSString *reviewedProfileID = [self.profileID copy]; NSNumber *reviewedVersion = [reviewedPartner[@"version"] copy] ?: @0;
    if ([reviewedPartner[@"providerType"] isEqual:@"organization"]) {
        BOOL choosesPlan = [action isEqual:@"create"] || [action isEqual:@"change_plan"];
        if (![reviewedPartner[@"version"] isKindOfClass:NSNumber.class] ||
            ([action isEqual:@"create"] && [reviewedPartner[@"status"] isEqual:@"unmanaged"] &&
             (reviewedVersion.integerValue != 0 || ![reviewedPlan[@"id"] isEqual:reviewedPartner[@"planId"]])) ||
            (choosesPlan && (![reviewedPlan[@"providerType"] isEqual:@"organization"] ||
                             ![reviewedPlan[@"status"] isEqual:@"active"] ||
                             PPSSubString(reviewedPlan[@"planHash"]).length != 64))) {
            self.reviewingRequestID = nil;
            [self loadDossier];
            return;
        }
    }
    NSString *reviewedRequestID = [self.reviewingRequestID copy]; self.reviewingRequestID = nil;
    // Renew the accepted terms. A new plan or change uses the exact option being reviewed.
    NSDictionary *terms = [action isEqual:@"renew"] ? PPSSubDict(PPSSubDict(reviewedPartner[@"subscription"])[@"planSnapshot"]) : PPSSubDict(reviewedPlan);
    NSDecimalNumber *due = [PPFinanceNavigation amountDue:action plan:terms];
    if (!due) {
        [PPAlertHelper showWarningIn:self title:kLang(@"PartnerReq_Changed") subtitle:kLang(@"PartnerReq_RefreshBeforeReview")];
        return;
    }
    if (due.doubleValue > 0 && (!self.canRecordPayments || !PPProviderService.canManagePartnerPayments)) {
        [PPAlertHelper showWarningIn:self title:kLang(@"Fin_PaymentRequired") subtitle:kLang(@"Fin_PaymentPermission")];
        return;
    }
    PPSSubscriptionConfirmationController *form = [PPSSubscriptionConfirmationController new];
    form.amountDue = due;
    form.paymentCurrency = PPSSubString(terms[@"currency"]);
    form.canRecordPayments = self.canRecordPayments;
    form.partner = reviewedPartner; form.action = action; form.plan = reviewedPlan;
    __weak typeof(self) weakSelf = self;
    form.onConfirm = ^(NSString *reason, NSDictionary *extra) {
        __strong typeof(weakSelf) self = weakSelf; if (!self || ![self mayWrite] || self.pendingCommand || ![self.profileID isEqualToString:reviewedProfileID] || ![self.actions containsObject:action]) return;
        if (due.doubleValue > 0 && (!self.canRecordPayments || !PPProviderService.canManagePartnerPayments ||
            ![extra[@"collectedAmount"] isEqualToNumber:due] || !PPSSubString(extra[@"paymentReference"]).length ||
            !PPSSubString(extra[@"paymentMethod"]).length)) {
            [PPAlertHelper showWarningIn:self title:kLang(@"Fin_PaymentRequired") subtitle:kLang(@"Fin_PaymentPermission")];
            return;
        }
        NSMutableDictionary *payload = [@{@"profileId":reviewedProfileID, @"action":action, @"expectedVersion":reviewedVersion,
            @"reason":reason, @"idempotencyKey":NSUUID.UUID.UUIDString.lowercaseString} mutableCopy];
        if (reviewedPlan) { payload[@"planId"] = PPSSubString(reviewedPlan[@"id"]); payload[@"expectedPlanHash"] = PPSSubString(reviewedPlan[@"planHash"]); }
        if (reviewedRequestID.length) payload[@"requestId"] = reviewedRequestID;
        [payload addEntriesFromDictionary:extra];
        BOOL organization = [reviewedPartner[@"providerType"] isEqual:@"organization"];
        if (organization) {
            NSString *intent = PPSOrganizationTermIntent(self.actorUID, payload);
            if (!intent.length) { [self loadDossier]; return; }
            payload[@"idempotencyKey"] = intent;
        }
        self.pendingCommand = payload.copy;
        // Billing references and partner communications stay in memory for exact retries.
        if (!organization && !extra.count) [[NSUserDefaults standardUserDefaults] setObject:self.pendingCommand forKey:self.draftKey];
        [self sendPending];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:form];
    if (@available(iOS 15.0, *)) nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.largeDetent];
    [self presentViewController:nav animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
- (void)sendPending {
    if (![self mayWrite] || self.loading || self.submitting || !self.pendingCommand) return;
    self.submitting = YES; self.modalInPresentation = YES; self.navigationController.modalInPresentation = YES; self.navigationItem.leftBarButtonItem.enabled = NO;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.statusMessage = kLang(@"PartnerSub_Saving"); [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    [[PPProviderService shared] executeSubscriptionCommand:self.pendingCommand completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf; if (!self) return;
        self.submitting = NO; self.modalInPresentation = NO; self.navigationController.modalInPresentation = NO; self.navigationItem.leftBarButtonItem.enabled = YES;
        self.navigationItem.rightBarButtonItem.enabled = YES;
        if (![self canRead]) { [self clearUnauthorizedDossier]; self.statusMessage = kLang(@"PartnerSub_Permission"); [self.tableView reloadData]; return; }
        if (error) {
            BOOL finalError = PPSSubCommandWasRejected(error);
            if (finalError) { self.pendingCommand = nil; [[NSUserDefaults standardUserDefaults] removeObjectForKey:self.draftKey]; [self loadDossier]; }
            self.statusMessage = finalError ? PPSSubCommandFailure(error) : kLang(@"PartnerSub_Uncertain");
            [self.tableView reloadData];
            if (finalError) [PPAlertHelper showErrorIn:self title:kLang(@"PartnerSub_UpdateFailed") subtitle:self.statusMessage];
            else [PPAlertHelper showWarningIn:self title:kLang(@"PartnerSub_UpdateFailed") subtitle:self.statusMessage];
            return;
        }
        NSDictionary *confirmed = PPSSubDict(result[@"partner"]);
        if (![result[@"ok"] isKindOfClass:NSNumber.class] || ![result[@"ok"] boolValue] ||
            ![result[@"contractVersion"] isKindOfClass:NSNumber.class] || [result[@"contractVersion"] integerValue] != 1 ||
            !PPSSubString(result[@"commandId"]).length || ![PPSSubString(confirmed[@"profileId"]) isEqualToString:self.profileID] ||
            (self.pendingCommand[@"collectedAmount"] && !PPSSubString(result[@"invoiceId"]).length) ||
            ![confirmed[@"version"] isKindOfClass:NSNumber.class]) {
            self.statusMessage = kLang(@"PartnerSub_Uncertain"); [self.tableView reloadData]; return;
        }
        self.pendingCommand = nil; [[NSUserDefaults standardUserDefaults] removeObjectForKey:self.draftKey];
        self.partner = PPSSubDict(result[@"partner"]); self.statusMessage = kLang(@"PartnerSub_Saved"); [self.tableView reloadData];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, kLang(@"PartnerSub_Saved")); [self loadDossier];
    }];
}
@end

@implementation PPSSubscriptionConfirmationController
- (UITextField *)appendFinanceField:(NSString *)title stack:(UIStackView *)stack {
    UITextField *field = [UITextField new];
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.placeholder = title; field.accessibilityLabel = title;
    field.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[Styling fontRegular:17]];
    field.textAlignment = Language.alignmentForCurrentLanguage;
    [field addTarget:self action:@selector(revealFinanceField:) forControlEvents:UIControlEventEditingDidBegin];
    field.adjustsFontForContentSizeCategory = YES;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    [field addTarget:self action:@selector(updateReasonState) forControlEvents:UIControlEventEditingChanged];
    [stack addArrangedSubview:field];
    return field;
}
- (void)addFinancialFields:(UIStackView *)stack {
    __weak typeof(self) weakSelf = self;
    BOOL reject = [self.action isEqual:@"reject_request"];
    if (!reject && (!self.canRecordPayments || self.amountDue.doubleValue <= 0)) return;
    UILabel *hint = PPSSubLabel(UIFontTextStyleSubheadline, YES);
    hint.text = kLang(reject ? @"Fin_PartnerHint" : @"Fin_PaymentRequired");
    [stack addArrangedSubview:hint];
    NSArray *choices = nil;
    if (reject) {
        self.partnerMessage = [self appendFinanceField:kLang(@"Fin_PartnerMessage") stack:stack];
        choices = @[@"FixDocs", @"CheckPlan"];
    } else {
        UILabel *amount = PPSSubLabel(UIFontTextStyleHeadline, YES);
        amount.text = PPSSubIsolate(PPProviderMoneyText(self.amountDue.doubleValue, self.paymentCurrency));
        [stack addArrangedSubview:amount];
        self.paymentGuidance = PPSSubLabel(UIFontTextStyleFootnote, NO);
        self.paymentGuidance.text = kLang(@"Fin_PaymentHint");
        [stack addArrangedSubview:self.paymentGuidance];
        self.paymentReference = [self appendFinanceField:kLang(@"Fin_Reference") stack:stack];
        NSString *field = [NSString stringWithFormat:@"%@ · %@", kLang(@"Fin_Amount"), PPSSubIsolate(self.paymentCurrency)];
        self.collectedAmount = [self appendFinanceField:field stack:stack];
        self.collectedAmount.keyboardType = UIKeyboardTypeDecimalPad;
        choices = @[@"bank_transfer", @"instapay", @"wallet", @"cash_office", @"other"];
    }
    UIButton *choose = [UIButton buttonWithType:UIButtonTypeSystem];
    __weak UIButton *weakButton = choose;
    [choose setTitle:kLang(reject ? @"Fin_Templates" : @"Fin_Method") forState:UIControlStateNormal];
    choose.titleLabel.adjustsFontForContentSizeCategory = YES;
    choose.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [choose.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    NSMutableArray *actions = [NSMutableArray array];
    for (NSString *key in choices) {
        NSString *title = PPSSubKey(@"Fin_", key);
        [actions addObject:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(__kindof UIAction *action) {
            if (reject) weakSelf.partnerMessage.text = title;
            else {
                weakSelf.paymentMethod = key;
                [weakButton setTitle:title forState:UIControlStateNormal];
            }
            [weakSelf updateReasonState];
        }]];
    }
    choose.showsMenuAsPrimaryAction = YES;
    choose.menu = [UIMenu menuWithTitle:@"" children:actions];
    [stack addArrangedSubview:choose];
}
- (NSDictionary *)financialFields {
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSString *note = [self.partnerMessage.text stringByTrimmingCharactersInSet:space];
    if (note.length > 300) return nil;
    if (note.length) return @{@"partnerMessage":note};
    NSString *ref = [self.paymentReference.text stringByTrimmingCharactersInSet:space];
    NSString *amount = [self.collectedAmount.text stringByTrimmingCharactersInSet:space];
    if (self.amountDue.doubleValue <= 0) return @{};
    if (!self.canRecordPayments || !PPProviderService.canManagePartnerPayments || !self.paymentCurrency.length ||
        [ref rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return nil;
    if (!ref.length || ref.length > 120 || !self.paymentMethod.length) return nil;
    NSMutableString *normalized = [NSMutableString string];
    for (NSUInteger i = 0; i < amount.length; ++i) {
        unichar c = [amount characterAtIndex:i];
        if (c >= 0x660 && c <= 0x669) c = c - 0x660 + '0';
        if (c >= 0x6F0 && c <= 0x6F9) c = c - 0x6F0 + '0';
        if (c == 0x66B || c == ',') c = '.';
        [normalized appendFormat:@"%C",c];
    }
    NSString *currency = self.paymentCurrency;
    BOOL third = [@[@"BHD", @"KWD", @"OMR", @"JOD", @"IQD", @"LYD", @"TND"] containsObject:currency];
    NSString *pattern = third ? @"[0-9]{1,10}([.][0-9]{1,3})?" : @"[0-9]{1,10}([.][0-9]{1,2})?";
    if (![[NSPredicate predicateWithFormat:@"SELF MATCHES %@", pattern] evaluateWithObject:normalized]) return nil;
    NSDecimalNumber *value = [NSDecimalNumber decimalNumberWithString:normalized locale:@{NSLocaleDecimalSeparator:@"."}];
    if (value.doubleValue <= 0 || value.doubleValue > 1e9 || !isfinite(value.doubleValue) || ![value isEqualToNumber:self.amountDue]) return nil;
    return @{@"paymentReference":ref, @"paymentMethod":self.paymentMethod, @"collectedAmount":value};
}

- (void)viewDidLoad {
    [super viewDidLoad]; self.title = PPSSubAction(self.action); self.view.backgroundColor = PPProviderCanvasColor();
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];

    self.scrollView = [UIScrollView new]; self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES; self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.view addSubview:self.scrollView];
    UIView *content = [UIView new]; content.translatesAutoresizingMaskIntoConstraints = NO; [self.scrollView addSubview:content];

    UIView *identity = PPSubscriptionIdentity(PPSSubString(self.partner[@"displayName"]), PPProviderLocalizedType(self.partner[@"providerType"]), @"", PPProviderSecondaryTextColor());
    UILabel *effectCaption = PPSubscriptionLabel(UIFontTextStyleFootnote, 13, YES);
    effectCaption.text = kLang(@"PartnerSub_ReviewChange"); effectCaption.textColor = PPProviderSecondaryTextColor();
    UILabel *effectTitle = PPSubscriptionLabel(UIFontTextStyleTitle2, 22, YES); effectTitle.text = PPSSubAction(self.action);
    UILabel *effect = PPSubscriptionLabel(UIFontTextStyleBody, 15, NO); effect.text = PPSSubKey(@"PartnerSub_Impact_", self.action);
    effect.textColor = PPProviderSecondaryTextColor();
    UIStackView *effectBlock = [[UIStackView alloc] initWithArrangedSubviews:@[effectCaption, effectTitle, effect]];
    effectBlock.axis = UILayoutConstraintAxisVertical; effectBlock.spacing = 8;

    UIView *planReview = [[PPSSubscriptionTerms alloc] initWithPartner:self.partner proposal:PPSSubDict(self.plan)];
    BOOL rejecting = [self.action isEqualToString:@"reject_request"];
    BOOL acceptsReceipt = self.canRecordPayments && self.amountDue.doubleValue > 0;
    UIView *manualNotice = PPSubscriptionNotice(kLang(@"PartnerSub_ManualTerms"), @"info.circle", NO);
    UILabel *reasonTitle = PPSubscriptionLabel(UIFontTextStyleHeadline, 17, YES); reasonTitle.text = kLang(@"PartnerSub_Reason");
    reasonTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
    self.reasonEditor = [PPSubscriptionReasonView new]; self.reasonView = self.reasonEditor.textView; self.reasonView.delegate = self;
    self.reasonGuidance = PPSubscriptionLabel(UIFontTextStyleFootnote, 13, NO); self.reasonGuidance.textColor = PPProviderSecondaryTextColor();
    UIStackView *reasonBlock = [[UIStackView alloc] initWithArrangedSubviews:@[reasonTitle, self.reasonEditor, self.reasonGuidance]];
    reasonBlock.axis = UILayoutConstraintAxisVertical; reasonBlock.spacing = 10;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[identity, planReview, effectBlock]];
    if (!rejecting && !acceptsReceipt) [stack addArrangedSubview:manualNotice];
    [stack addArrangedSubview:reasonBlock];
    [self addFinancialFields:stack];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 24; stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:stack];

    UIView *dock = [UIView new]; dock.translatesAutoresizingMaskIntoConstraints = NO; dock.backgroundColor = PPProviderCanvasColor();
    [self.view addSubview:dock];
    NSString *commit = rejecting ? PPSSubAction(self.action) : PPSSubKey(@"PartnerSub_Commit_", self.action);
    self.confirmButton = PPSubscriptionCommitButton(commit, rejecting || [self.action isEqualToString:@"cancel"]);
    self.confirmButton.translatesAutoresizingMaskIntoConstraints = NO; self.confirmButton.enabled = NO;
    [self.confirmButton addTarget:self action:@selector(confirm) forControlEvents:UIControlEventTouchUpInside]; [dock addSubview:self.confirmButton];
    NSLayoutConstraint *preferredContentWidth = [stack.widthAnchor constraintEqualToAnchor:content.widthAnchor constant:-40];
    NSLayoutConstraint *preferredButtonWidth = [self.confirmButton.widthAnchor constraintEqualToAnchor:dock.widthAnchor constant:-40];
    preferredContentWidth.priority = UILayoutPriorityDefaultHigh; preferredButtonWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[[self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:dock.topAnchor],
        [dock.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [dock.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [dock.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [self.confirmButton.topAnchor constraintEqualToAnchor:dock.topAnchor constant:12], [self.confirmButton.bottomAnchor constraintEqualToAnchor:dock.bottomAnchor constant:-12],
        [self.confirmButton.centerXAnchor constraintEqualToAnchor:dock.centerXAnchor],
        [self.confirmButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:dock.leadingAnchor constant:20],
        [self.confirmButton.trailingAnchor constraintLessThanOrEqualToAnchor:dock.trailingAnchor constant:-20],
        [self.confirmButton.widthAnchor constraintLessThanOrEqualToConstant:640], preferredButtonWidth,
        [content.leadingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.trailingAnchor],
        [content.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor],
        [content.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor],
        [content.widthAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.widthAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20], [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [stack.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-20],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:640], preferredContentWidth]];

    UIToolbar *toolbar = [UIToolbar new]; [toolbar sizeToFit]; toolbar.items = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(endEditing)]]; self.reasonView.inputAccessoryView = toolbar;
    self.paymentReference.inputAccessoryView = toolbar;
    self.collectedAmount.inputAccessoryView = toolbar;
    self.partnerMessage.inputAccessoryView = toolbar;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardDidShow:) name:UIKeyboardDidShowNotification object:nil];
    [self updateReasonState];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)endEditing { [self.view endEditing:YES]; }
- (void)cancel { if (!self.confirming) [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:nil]; }
- (void)confirm {
    NSString *reason = [self.reasonView.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; if (reason.length < 3 || reason.length > 500) return;
    if (self.confirming) return;
    NSDictionary *extra = [self financialFields];
    if (!extra) { [self updateReasonState]; return; }
    self.confirming = YES; self.confirmButton.enabled = NO; self.navigationItem.leftBarButtonItem.enabled = NO;
    self.modalInPresentation = YES; self.navigationController.modalInPresentation = YES;
    [self endEditing]; void (^callback)(NSString *, NSDictionary *) = self.onConfirm;
    [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:^{ if (callback) callback(reason, extra); }];
}
- (void)updateReasonState {
    NSUInteger length = [self.reasonView.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length;
    BOOL fieldsValid = [self financialFields] != nil;
    BOOL valid = length >= 3 && length <= 500 && fieldsValid;
    self.confirmButton.enabled = valid && !self.confirming;
    [self.reasonEditor updateCount:length limit:500 placeholderVisible:self.reasonView.text.length == 0 exceedsLimit:length > 500];
    self.reasonGuidance.text = kLang(length > 500 ? @"PartnerSub_ReasonTooLong" : @"PartnerSub_ReasonHint");
    self.reasonGuidance.textColor = length > 500 ? [UIColor ppError] : PPProviderSecondaryTextColor();
    NSString *financeHint = kLang(self.partnerMessage ? @"Fin_PartnerMessage" : @"Fin_PaymentHint");
    BOOL incomplete = !fieldsValid && self.collectedAmount.text.length && self.paymentReference.text.length && self.paymentMethod.length;
    self.paymentGuidance.text = incomplete ? kLang(@"Fin_PaymentMismatch") : financeHint;
    self.paymentGuidance.textColor = incomplete ? UIColor.ppError : PPProviderSecondaryTextColor();
    self.confirmButton.accessibilityHint = valid ? nil : (fieldsValid ? self.reasonGuidance.text : (self.paymentGuidance.text ?: financeHint));
}
- (void)textViewDidChange:(UITextView *)textView {
    [self updateReasonState]; [textView invalidateIntrinsicContentSize]; [self.view layoutIfNeeded]; [self revealReasonCaret];
}
- (void)textViewDidBeginEditing:(UITextView *)textView { [self.reasonEditor setEditing:YES]; [self revealReasonCaret]; }
- (void)textViewDidEndEditing:(UITextView *)textView { [self.reasonEditor setEditing:NO]; }
- (void)textViewDidChangeSelection:(UITextView *)textView { if (textView.isFirstResponder) [self revealReasonCaret]; }
- (void)revealFinanceField:(UITextField *)field {
    CGRect target = [field convertRect:CGRectInset(field.bounds, 0, -12) toView:self.scrollView];
    [self.scrollView scrollRectToVisible:target animated:NO];
}
- (void)keyboardDidShow:(NSNotification *)notification {
    [self.view layoutIfNeeded];
    if (self.paymentReference.isFirstResponder) [self revealFinanceField:self.paymentReference];
    else if (self.collectedAmount.isFirstResponder) [self revealFinanceField:self.collectedAmount];
    else if (self.partnerMessage.isFirstResponder) [self revealFinanceField:self.partnerMessage];
    else [self revealReasonCaret];
}
- (void)revealReasonCaret {
    if (!self.view.window || !self.reasonView.isFirstResponder || !self.reasonView.selectedTextRange) return;
    CGRect caret = [self.reasonView caretRectForPosition:self.reasonView.selectedTextRange.end];
    CGRect visibleTarget = [self.reasonView convertRect:CGRectInset(caret, -8, -12) toView:self.scrollView];
    [self.scrollView scrollRectToVisible:visibleTarget animated:NO];
}
@end
