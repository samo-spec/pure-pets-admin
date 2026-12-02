#import "SplashViewController.h"

// SOV11 — native branded launch fallback. The session owner controls routing;
// this presentation does not infer readiness or schedule a transition.
@implementation SplashViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor ppBackground];
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];

    UIView *seal = [UIView new];
    seal.translatesAutoresizingMaskIntoConstraints = NO;
    seal.backgroundColor = [UIColor ppSurface];
    seal.layer.cornerRadius = 62.0;
    seal.layer.borderWidth = 1.0;
    seal.layer.borderColor = [[UIColor ppPrimary] colorWithAlphaComponent:0.18].CGColor;
    seal.accessibilityElementsHidden = YES;

    UIImage *image = [UIImage imageNamed:@"pure shelid icon filled full size"] ?: [UIImage imageNamed:@"AD_LOGO"];
    UIImageView *logo = [[UIImageView alloc] initWithImage:image];
    logo.translatesAutoresizingMaskIntoConstraints = NO;
    logo.contentMode = UIViewContentModeScaleAspectFit;
    [seal addSubview:logo];

    UILabel *brand = [UILabel new];
    brand.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleTitle1] scaledFontForFont:[Styling fontBold:30.0]];
    brand.adjustsFontForContentSizeCategory = YES;
    brand.text = kLang(@"StaffLogin_Brand");
    brand.textColor = [UIColor ppTextPrimary];
    brand.textAlignment = NSTextAlignmentCenter;
    brand.numberOfLines = 0;
    brand.accessibilityTraits = UIAccessibilityTraitHeader;

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = [UIColor ppPrimary];
    spinner.accessibilityElementsHidden = YES;
    [spinner startAnimating];

    UILabel *status = [UILabel new];
    status.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[Styling fontMedium:17.0]];
    status.adjustsFontForContentSizeCategory = YES;
    status.text = kLang(@"Please wait");
    status.textColor = [UIColor ppTextSecondary];
    status.textAlignment = NSTextAlignmentCenter;
    status.numberOfLines = 0;
    status.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[seal, brand, spinner, status]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 14.0;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *center = [stack.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor];
    center.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [seal.widthAnchor constraintEqualToConstant:124.0],
        [seal.heightAnchor constraintEqualToConstant:124.0],
        [logo.centerXAnchor constraintEqualToAnchor:seal.centerXAnchor],
        [logo.centerYAnchor constraintEqualToAnchor:seal.centerYAnchor],
        [logo.widthAnchor constraintEqualToConstant:76.0],
        [logo.heightAnchor constraintEqualToConstant:76.0],
        [stack.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:20.0],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-20.0],
        [stack.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:12.0],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-12.0],
        center
    ]];
}
@end
