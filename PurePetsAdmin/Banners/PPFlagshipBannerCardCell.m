//
//  PPFlagshipBannerCardCell.m
//  PurePetsAdmin
//

#import "PPFlagshipBannerCardCell.h"
#import "PPDesignTokens.h"
#import "Language.h"
#import "Styling.h"
#import "PPImageManager.h"

static NSString *PPBannerTrim(NSString *value) {
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

// The shared loader can restore a placeholder on cancellation. Give each
// request a separate target so a late failure cannot clear a new image.
@interface PPPlacementImage : UIImageView
@property (nonatomic, strong) UIImageView *requestTarget;
@end

@implementation PPPlacementImage

- (void)cancel {
    UIImageView *old = self.requestTarget;
    self.requestTarget = nil;
    if (old) [[PPImageManager sharedManager] cancelLoadForImageView:old];
    self.image = nil;
}

- (void)load:(NSURL *)URL completion:(void (^)(UIImage *))completion {
    [self cancel];
    if (!URL) return;
    self.requestTarget = [[UIImageView alloc] initWithFrame:self.bounds];
    __weak UIImageView *target = self.requestTarget;
    __weak typeof(self) weakSelf = self;
    // The convenience overload returns a one-pixel placeholder on failure.
    // Request no placeholder so an unavailable asset can offer a real retry.
    [[PPImageManager sharedManager] setImageFromUrl:URL.absoluteString toImageView:self.requestTarget
                                           options:0 context:nil placeholder:nil fadeType:PPImageFadeTypeNone duration:0
                                        completion:^(UIImage *image, NSError *error, BOOL fromCache) {
        __strong typeof(weakSelf) slot = weakSelf;
        if (!target || target != slot.requestTarget) return;
        slot.requestTarget = nil;
        slot.image = error ? nil : image;
        if (completion) completion(slot.image);
    }];
}

- (void)dealloc {
    if (_requestTarget) [[PPImageManager sharedManager] cancelLoadForImageView:_requestTarget];
}

@end

static PPPlacementImage *PPBannerImage(UIViewContentMode mode) {
    PPPlacementImage *view = [PPPlacementImage new];
    view.contentMode = mode;
    view.clipsToBounds = YES;
    view.isAccessibilityElement = NO;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.userInteractionEnabled = NO;
    [view setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [view setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    return view;
}

static UILabel *PPBannerLabel(CGFloat size, BOOL bold, UIColor *color) {
    UILabel *label = [UILabel new];
    UIFont *font = bold ? [Styling fontBold:size] : [Styling fontMedium:size];
    label.font = [[UIFontMetrics metricsForTextStyle:(size >= 18 ? UIFontTextStyleHeadline : UIFontTextStyleSubheadline)] scaledFontForFont:font];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textAlignment = [Language alignmentForCurrentLanguage];
    label.textColor = color;
    [label setContentCompressionResistancePriority:999 forAxis:UILayoutConstraintAxisVertical];
    return label;
}

static UIStackView *PPBannerStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis, CGFloat spacing) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis;
    stack.spacing = spacing;
    stack.alignment = axis == UILayoutConstraintAxisHorizontal ? UIStackViewAlignmentCenter : UIStackViewAlignmentFill;
    return stack;
}

static UIButton *PPBannerButton(NSString *symbol, NSString *title, UIColor *color, UIColor *fill, id target, SEL action) {
    UIButtonConfiguration *style = UIButtonConfiguration.plainButtonConfiguration;
    style.imagePadding = 6;
    style.contentInsets = NSDirectionalEdgeInsetsMake(6, 9, 6, 9);
    style.titleLineBreakMode = NSLineBreakByWordWrapping;
    style.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
        NSMutableDictionary *updated = attributes.mutableCopy;
        updated[NSFontAttributeName] = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline] scaledFontForFont:[Styling fontBold:16]];
        return updated;
    };
    UIButton *button = [UIButton buttonWithConfiguration:style primaryAction:nil];
    button.backgroundColor = fill;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.cornerRadius = 14;
    button.tintColor = color;
    [button setTitleColor:color forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    NSLayoutConstraint *height = [button.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    NSLayoutConstraint *width = [button.widthAnchor constraintGreaterThanOrEqualToConstant:44];
    height.priority = width.priority = 999;
    [NSLayoutConstraint activateConstraints:@[height, width]];
    return button;
}

#pragma mark - Reusable filmstrip

@interface PPPlacementThumbnail : UICollectionViewCell
@property (nonatomic, strong) PPPlacementImage *art;
@property (nonatomic, strong) UILabel *ordinal;
- (void)markCurrent:(BOOL)current;
@end

@implementation PPPlacementThumbnail

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.isAccessibilityElement = YES;
        self.layer.cornerRadius = 14;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        _art = PPBannerImage(UIViewContentModeScaleAspectFill);
        _art.backgroundColor = UIColor.ppSecondarySurface;
        _art.tintColor = UIColor.ppTextSecondary;
        _art.layer.cornerRadius = 10;
        _art.layer.cornerCurve = kCACornerCurveContinuous;
        [self.contentView addSubview:_art];
        _ordinal = PPBannerLabel(12, YES, UIColor.whiteColor);
        _ordinal.translatesAutoresizingMaskIntoConstraints = NO;
        _ordinal.backgroundColor = [UIColor colorWithWhite:0 alpha:0.74];
        _ordinal.layer.cornerRadius = 9;
        _ordinal.clipsToBounds = YES;
        _ordinal.textAlignment = NSTextAlignmentCenter;
        _ordinal.numberOfLines = 1;
        _ordinal.adjustsFontSizeToFitWidth = YES;
        [self.contentView addSubview:_ordinal];
        [NSLayoutConstraint activateConstraints:@[
            [_art.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:4],
            [_art.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-4],
            [_art.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:4],
            [_art.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-4],
            [_ordinal.leadingAnchor constraintEqualToAnchor:_art.leadingAnchor constant:3],
            [_ordinal.bottomAnchor constraintEqualToAnchor:_art.bottomAnchor constant:-3],
            [_ordinal.widthAnchor constraintGreaterThanOrEqualToConstant:19],
            [_ordinal.widthAnchor constraintLessThanOrEqualToConstant:58],
            [_ordinal.heightAnchor constraintGreaterThanOrEqualToConstant:19]
        ]];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self.art cancel];
}

- (void)configure:(PPBannerViewModel *)banner number:(NSInteger)number selected:(BOOL)selected {
    NSURL *url = banner.backgroundImageURL ?: banner.sampleImageURL ?: banner.badgeImageURL;
    if (url) {
        self.art.contentMode = UIViewContentModeScaleAspectFill;
        __weak typeof(self) weakSelf = self;
        [self.art load:url completion:^(UIImage *image) {
            if (image) return;
            weakSelf.art.contentMode = UIViewContentModeCenter;
            weakSelf.art.image = [UIImage systemImageNamed:@"exclamationmark.icloud"];
        }];
    } else {
        [self.art cancel];
        self.art.contentMode = UIViewContentModeCenter;
        self.art.image = [UIImage systemImageNamed:@"photo"];
    }
    self.ordinal.text = [NSString stringWithFormat:@"%ld", (long)number];
    [self markCurrent:selected];
    self.layer.borderColor = [UIColor.ppAccentText resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", self.ordinal.text,
                               [PPFlagshipBannerCardCell displayTitleForBanner:banner]];
    self.accessibilityValue = [PPFlagshipBannerCardCell reviewReasonForBanner:banner];
}

- (void)markCurrent:(BOOL)current {
    self.layer.borderWidth = current ? 2 : 0;
    self.accessibilityTraits = UIAccessibilityTraitButton | (current ? UIAccessibilityTraitSelected : 0);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    self.layer.borderColor = [UIColor.ppAccentText resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}
@end

#pragma mark - Placement

@interface PPFlagshipBannerCardCell () <UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong, nullable) MainBannerModel *groupModel;
@property (nonatomic, strong, nullable) PPBannerViewModel *bannerModel;
@property (nonatomic, copy) NSArray<PPBannerViewModel *> *visibleBanners;
@property (nonatomic) BOOL canManage;
@property (nonatomic) NSUInteger artworkGeneration;
@property (nonatomic) NSUInteger pendingImages;
@property (nonatomic) BOOL downloadFailed;
@property (nonatomic) BOOL revealSelection;
@property (nonatomic, strong) UILabel *placementLabel;
@property (nonatomic, strong) UILabel *groupInfo;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *summary;
@property (nonatomic, strong) UILabel *destination;
@property (nonatomic, strong) UILabel *timeAndTaps;
@property (nonatomic, strong) UILabel *issueLabel;
@property (nonatomic, strong) UIButton *groupMenu;
@property (nonatomic, strong) UIButton *visibility;
@property (nonatomic, strong) UIButton *add;
@property (nonatomic, strong) UIButton *remedy;
@property (nonatomic, strong) UIButton *edit;
@property (nonatomic, strong) UIButton *preview;
@property (nonatomic, strong) UIButton *more;
@property (nonatomic, strong) UIStackView *heading;
@property (nonatomic, strong) UIStackView *filmstrip;
@property (nonatomic, strong) UIStackView *recovery;
@property (nonatomic, strong) UIStackView *actions;
@property (nonatomic, strong) NSLayoutConstraint *equalActions;
@property (nonatomic, strong) UIControl *canvas;
@property (nonatomic, strong) PPPlacementImage *backdrop;
@property (nonatomic, strong) PPPlacementImage *product;
@property (nonatomic, strong) PPPlacementImage *badge;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UICollectionView *strip;
@end

@implementation PPFlagshipBannerCardCell

+ (NSString *)reuseIdentifier { return NSStringFromClass(self); }

+ (NSString *)displayTitleForBanner:(PPBannerViewModel *)banner {
    NSString *title = PPBannerTrim(banner.localizedTitleText);
    if (!title.length) title = PPBannerTrim([Language isRTL] ? banner.titleTextEn : banner.titleTextAr);
    return title.length ? title : kLang(@"Placement_Untitled");
}

+ (NSString *)reviewReasonForBanner:(PPBannerViewModel *)banner {
    BOOL noArt = !(banner.backgroundImageURL || banner.sampleImageURL || banner.badgeImageURL);
    BOOL noEnglish = !PPBannerTrim(banner.titleTextEn).length;
    BOOL noArabic = !PPBannerTrim(banner.titleTextAr).length;
    if (noArt && noEnglish && noArabic) return kLang(@"Placement_NoArtOrTitle");
    if (noArt) return kLang(@"Placement_NoArt");
    if (noEnglish && noArabic) return kLang(@"Placement_NoTitle");
    if (noEnglish) return kLang(@"Placement_NoEnglish");
    if (noArabic) return kLang(@"Placement_NoArabic");
    return nil;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.isAccessibilityElement = NO;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
        self.backgroundColor = UIColor.clearColor;
        self.contentView.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(6, 18, 10, 18);
        self.contentView.insetsLayoutMarginsFromSafeArea = NO;
        [self buildPlacement];
    }
    return self;
}

- (void)buildPlacement {
    UIColor *tint = UIColor.ppAccentText;
    UIColor *soft = [tint colorWithAlphaComponent:0.10];
    self.placementLabel = PPBannerLabel(20, YES, UIColor.ppTextPrimary);
    self.placementLabel.accessibilityTraits |= UIAccessibilityTraitHeader;
    self.groupInfo = PPBannerLabel(15, NO, UIColor.ppTextSecondary);
    UIStackView *identity = PPBannerStack(@[self.placementLabel, self.groupInfo], UILayoutConstraintAxisVertical, 3);
    self.groupMenu = PPBannerButton(@"ellipsis", nil, UIColor.ppTextPrimary, UIColor.clearColor, self, @selector(onGroupMenu));
    self.visibility = PPBannerButton(@"eye", nil, tint, soft, self, @selector(onVisibility));
    self.visibility.accessibilityIdentifier = @"placement.visibility";
    [self.visibility setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh + 1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *tools = PPBannerStack(@[self.visibility, self.groupMenu], UILayoutConstraintAxisHorizontal, 4);
    [self.groupMenu.widthAnchor constraintEqualToConstant:44].active = YES;
    self.heading = PPBannerStack(@[identity, tools], UILayoutConstraintAxisHorizontal, 6);

    [self buildCanvas];
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    layout.itemSize = CGSizeMake(78, 62);
    layout.minimumLineSpacing = 5;
    self.strip = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    self.strip.semanticContentAttribute = self.semanticContentAttribute;
    self.strip.backgroundColor = UIColor.clearColor;
    self.strip.showsHorizontalScrollIndicator = NO;
    self.strip.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.strip.delegate = self;
    self.strip.dataSource = self;
    [self.strip registerClass:PPPlacementThumbnail.class forCellWithReuseIdentifier:@"placement.item"];
    NSLayoutConstraint *height = [self.strip.heightAnchor constraintEqualToConstant:62];
    height.priority = UILayoutPriorityDefaultHigh;
    height.active = YES;
    self.add = PPBannerButton(@"plus", kLang(@"Placement_Add"), tint, soft, self, @selector(onAdd));
    [self.add setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    self.filmstrip = PPBannerStack(@[self.strip, self.add], UILayoutConstraintAxisHorizontal, 9);

    self.nameLabel = PPBannerLabel(19, YES, UIColor.ppTextPrimary);
    self.summary = PPBannerLabel(16, NO, UIColor.ppTextSecondary);
    self.destination = PPBannerLabel(16, NO, UIColor.ppTextPrimary);
    self.timeAndTaps = PPBannerLabel(15, NO, UIColor.ppTextSecondary);
    UIStackView *caption = PPBannerStack(@[self.nameLabel, self.summary, self.destination, self.timeAndTaps], UILayoutConstraintAxisVertical, 4);

    self.issueLabel = PPBannerLabel(16, YES, UIColor.ppTextPrimary);
    self.remedy = PPBannerButton(@"pencil", nil, tint, UIColor.clearColor, self, @selector(onRemedy));
    self.recovery = PPBannerStack(@[self.issueLabel, self.remedy], UILayoutConstraintAxisHorizontal, 10);
    self.recovery.backgroundColor = [UIColor.ppWarning colorWithAlphaComponent:0.12];
    self.recovery.layer.cornerRadius = 14;
    self.recovery.layoutMarginsRelativeArrangement = YES;
    self.recovery.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 12, 0, 12);
    [self.remedy setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh + 1 forAxis:UILayoutConstraintAxisHorizontal];

    self.preview = PPBannerButton(@"eye", kLang(@"Banners_Action_Preview"), UIColor.ppTextPrimary, UIColor.ppSecondarySurface, self, @selector(onPreview));
    self.edit = PPBannerButton(@"pencil", kLang(@"Banners_Action_Edit"), tint, soft, self, @selector(onEdit));
    self.more = PPBannerButton(@"ellipsis", nil, UIColor.ppTextPrimary, UIColor.clearColor, self, @selector(onMore));
    self.preview.accessibilityIdentifier = @"placement.preview";
    self.edit.accessibilityIdentifier = @"placement.edit";
    self.more.accessibilityIdentifier = @"placement.options";
    self.actions = PPBannerStack(@[self.preview, self.edit, self.more], UILayoutConstraintAxisHorizontal, 9);
    self.equalActions = [self.preview.widthAnchor constraintEqualToAnchor:self.edit.widthAnchor];
    self.equalActions.priority = UILayoutPriorityDefaultHigh;
    [self.more setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *body = PPBannerStack(@[self.heading, self.canvas, self.filmstrip, caption, self.recovery, self.actions],
                                     UILayoutConstraintAxisVertical, 13);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    body.backgroundColor = UIColor.ppCard;
    body.layer.cornerRadius = 23;
    body.layer.cornerCurve = kCACornerCurveContinuous;
    body.layoutMarginsRelativeArrangement = YES;
    body.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(14, 14, 14, 14);
    [self.contentView addSubview:body];
    UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
    NSLayoutConstraint *bottom = [body.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor];
    bottom.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [body.topAnchor constraintEqualToAnchor:margins.topAnchor],
        [body.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor], bottom
    ]];
    [self adaptLayoutForWidth:self.bounds.size.width];
}

- (void)buildCanvas {
    self.canvas = [UIControl new];
    self.canvas.layer.cornerRadius = 16;
    self.canvas.layer.cornerCurve = kCACornerCurveContinuous;
    self.canvas.clipsToBounds = YES;
    self.canvas.isAccessibilityElement = YES;
    self.canvas.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitImage;
    [self.canvas addTarget:self action:@selector(onPreview) forControlEvents:UIControlEventTouchUpInside];

    self.backdrop = PPBannerImage(UIViewContentModeScaleAspectFill);
    self.product = PPBannerImage(UIViewContentModeScaleAspectFit);
    self.badge = PPBannerImage(UIViewContentModeScaleAspectFit);
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.spinner.userInteractionEnabled = NO;
    self.spinner.hidesWhenStopped = YES;
    for (UIView *view in @[self.backdrop, self.product, self.badge, self.spinner]) {
        [self.canvas addSubview:view];
    }
    NSLayoutConstraint *ratio = [self.canvas.heightAnchor constraintEqualToAnchor:self.canvas.widthAnchor multiplier:0.50];
    ratio.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        ratio,
        [self.backdrop.leadingAnchor constraintEqualToAnchor:self.canvas.leadingAnchor],
        [self.backdrop.trailingAnchor constraintEqualToAnchor:self.canvas.trailingAnchor],
        [self.backdrop.topAnchor constraintEqualToAnchor:self.canvas.topAnchor],
        [self.backdrop.bottomAnchor constraintEqualToAnchor:self.canvas.bottomAnchor],
        [self.product.widthAnchor constraintEqualToAnchor:self.canvas.widthAnchor multiplier:0.52],
        [self.product.heightAnchor constraintEqualToAnchor:self.canvas.heightAnchor multiplier:0.90],
        [self.product.centerYAnchor constraintEqualToAnchor:self.canvas.centerYAnchor],
        [self.product.trailingAnchor constraintEqualToAnchor:self.canvas.trailingAnchor constant:-8],
        [self.badge.widthAnchor constraintEqualToAnchor:self.canvas.widthAnchor multiplier:0.18],
        [self.badge.heightAnchor constraintEqualToAnchor:self.canvas.heightAnchor multiplier:0.34],
        [self.badge.topAnchor constraintEqualToAnchor:self.canvas.topAnchor constant:10],
        [self.badge.leadingAnchor constraintEqualToAnchor:self.canvas.leadingAnchor constant:10],
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.canvas.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.canvas.centerYAnchor]
    ]];
}

- (void)adaptLayoutForWidth:(CGFloat)width {
    BOOL large = UIContentSizeCategoryCompareToCategory(self.traitCollection.preferredContentSizeCategory,
                                                        UIContentSizeCategoryExtraLarge) == NSOrderedDescending;
    BOOL compact = width > 0 && width < 370;
    BOOL stack = large || compact;
    if ((self.heading.axis == UILayoutConstraintAxisVertical) == stack &&
        (self.filmstrip.axis == UILayoutConstraintAxisVertical) == large) return;
    self.heading.axis = stack ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.heading.alignment = stack ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
    self.recovery.axis = stack ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.recovery.alignment = stack ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
    self.actions.axis = stack ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.actions.alignment = stack ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
    self.filmstrip.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.filmstrip.alignment = large ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
}

- (CGSize)systemLayoutSizeFittingSize:(CGSize)targetSize
        withHorizontalFittingPriority:(UILayoutPriority)horizontalFittingPriority
              verticalFittingPriority:(UILayoutPriority)verticalFittingPriority {
    [self adaptLayoutForWidth:targetSize.width];
    return [super systemLayoutSizeFittingSize:targetSize withHorizontalFittingPriority:horizontalFittingPriority
                      verticalFittingPriority:verticalFittingPriority];
}

- (void)layoutSubviews {
    [self adaptLayoutForWidth:self.bounds.size.width];
    [super layoutSubviews];
    if (!self.revealSelection || self.strip.hidden || CGRectIsEmpty(self.strip.bounds)) return;
    NSUInteger index = [self.visibleBanners indexOfObjectIdenticalTo:self.bannerModel];
    if (index == NSNotFound || index >= [self.strip numberOfItemsInSection:0]) return;
    self.revealSelection = NO;
    [self.strip scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:index inSection:0]
                      atScrollPosition:UICollectionViewScrollPositionCenteredHorizontally animated:NO];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self cancelArtwork];
    self.bannerModel = nil;
    self.groupModel = nil;
    self.visibleBanners = @[];
    self.delegate = nil;
    [self.strip reloadData];
}

- (void)configureWithBanner:(PPBannerViewModel *)banner group:(MainBannerModel *)group indexPath:(NSIndexPath *)indexPath {
    [self configureWithGroup:group visibleBanners:group.childBanners selected:banner placement:group.bannerViewID
                    subtitle:group.docID canManage:YES];
}

- (void)configureWithGroup:(MainBannerModel *)group
            visibleBanners:(NSArray<PPBannerViewModel *> *)banners
                  selected:(PPBannerViewModel *)selected
                 placement:(NSString *)placement
                  subtitle:(NSString *)subtitle
                 canManage:(BOOL)canManage {
    self.groupModel = group;
    self.visibleBanners = banners;
    self.canManage = canManage;
    self.placementLabel.text = placement;
    self.groupInfo.text = subtitle;
    self.groupMenu.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", kLang(@"Group Settings"), placement];
    self.groupMenu.accessibilityIdentifier = @"placement.settings";
    self.groupMenu.enabled = canManage;
    BOOL enabled = group.bannerViewVisible;
    NSString *state = enabled ? kLang(@"Banners_Group_Active") : kLang(@"Banners_Group_Hidden");
    UIColor *color = enabled ? UIColor.ppSuccess : UIColor.ppTextSecondary;
    [self.visibility setTitle:state forState:UIControlStateNormal];
    [self.visibility setImage:[UIImage systemImageNamed:enabled ? @"eye" : @"eye.slash"] forState:UIControlStateNormal];
    self.visibility.tintColor = color;
    self.visibility.backgroundColor = [color colorWithAlphaComponent:0.09];
    [self.visibility setTitleColor:UIColor.ppTextPrimary forState:UIControlStateNormal];
    self.visibility.enabled = canManage;
    self.visibility.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", placement, state];
    self.visibility.accessibilityHint = kLang(@"Placement_CompareHint");
    self.add.hidden = !canManage;
    self.add.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", kLang(@"Banners_Nav_AddBannerToGroup"), placement];
    self.add.accessibilityIdentifier = @"placement.add";
    [self.add setTitle:banners.count > 1 ? kLang(@"Placement_Add") : kLang(@"Banners_Nav_AddBannerToGroup") forState:UIControlStateNormal];
    self.edit.hidden = !canManage;
    [self adaptLayoutForWidth:self.bounds.size.width];
    [self displayBanner:(selected && [banners containsObject:selected]) ? selected : banners.firstObject reloadStrip:YES];
}

- (void)selectBanner:(PPBannerViewModel *)banner {
    if (banner && [self.visibleBanners containsObject:banner]) [self displayBanner:banner reloadStrip:NO];
}

- (void)displayBanner:(PPBannerViewModel *)banner reloadStrip:(BOOL)reloadStrip {
    [self cancelArtwork];
    self.bannerModel = banner;
    self.strip.hidden = self.visibleBanners.count < 2;
    self.filmstrip.hidden = self.strip.hidden && !self.canManage;
    self.revealSelection = !self.strip.hidden;
    if (reloadStrip) {
        [self.strip reloadData];
    } else {
        // Keep the focused thumbnail and any in-flight image loads alive.
        for (NSIndexPath *path in self.strip.indexPathsForVisibleItems) {
            PPPlacementThumbnail *item = (PPPlacementThumbnail *)[self.strip cellForItemAtIndexPath:path];
            [item markCurrent:path.item < self.visibleBanners.count && self.visibleBanners[path.item] == banner];
        }
    }
    self.actions.hidden = !banner;
    self.summary.hidden = self.destination.hidden = self.timeAndTaps.hidden = !banner;
    self.canvas.hidden = self.recovery.hidden = YES;
    if (!banner) {
        self.nameLabel.text = kLang(@"Placement_EmptyGroup");
        return;
    }

    NSString *title = [PPFlagshipBannerCardCell displayTitleForBanner:banner];
    self.nameLabel.text = title;
    self.summary.text = PPBannerTrim(banner.localizedDescText);
    self.summary.hidden = !self.summary.text.length;
    self.destination.text = [self destinationForBanner:banner];
    NSString *time = [self timeForBanner:banner];
    NSString *taps = [NSString stringWithFormat:kLang(@"Banners_Taps_Count_Format"), (long)banner.tapCount];
    self.timeAndTaps.text = time.length ? [NSString stringWithFormat:@"%@ · %@", taps, time] : taps;
    self.preview.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", kLang(@"Banners_Action_Preview"), title];
    self.canvas.accessibilityLabel = self.preview.accessibilityLabel;
    self.edit.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", kLang(@"Banners_Action_Edit"), title];
    self.more.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", kLang(@"Placement_BannerActions"), title];
    [self loadArtwork];
    [self setNeedsLayout];
}

- (NSString *)timeForBanner:(PPBannerViewModel *)banner {
    NSLocale *locale = [NSLocale localeWithLocaleIdentifier:[Language currentLanguageCode]];
    if (banner.expirationDate) {
        NSTimeInterval remaining = banner.expirationDate.timeIntervalSinceNow;
        if (remaining <= 0) return kLang(@"Expired");
        NSDateComponentsFormatter *duration = [NSDateComponentsFormatter new];
        NSCalendar *calendar = [NSCalendar.currentCalendar copy];
        calendar.locale = locale;
        duration.calendar = calendar;
        duration.unitsStyle = NSDateComponentsFormatterUnitsStyleAbbreviated;
        duration.allowedUnits = remaining < 60 ? NSCalendarUnitSecond :
            (NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute);
        duration.maximumUnitCount = 2;
        NSString *value = [duration stringFromTimeInterval:remaining];
        if (value.length) return [NSString stringWithFormat:kLang(@"Banners_Expires_In_Format"), value];
    }
    if (!banner.postDate) return banner.postDateText;
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = locale;
    date.dateStyle = NSDateFormatterMediumStyle;
    return [date stringFromDate:banner.postDate];
}

- (NSString *)destinationForBanner:(PPBannerViewModel *)banner {
    NSString *action;
    switch (banner.onTapAction) {
        case PPBannerOnTapViewAd: action = kLang(@"Banners_TapAction_Ad"); break;
        case PPBannerOnTapOpenUrl: action = kLang(@"Banners_TapAction_URL"); break;
        case PPBannerOnTapCallPhoneNumber: action = kLang(@"Banners_TapAction_Call"); break;
        case PPBannerOnTapWhatsApp: action = kLang(@"Banners_TapAction_WhatsApp"); break;
        case PPBannerOnTapViewAccessory: action = kLang(@"Banners_TapAction_Accessory"); break;
        default: action = kLang(@"Placement_Destination"); break;
    }
    NSString *value = PPBannerTrim(banner.onTapValue);
    return value.length ? [NSString stringWithFormat:@"%@ · \u2068%@\u2069", action, value] : action;
}

#pragma mark - Artwork lifecycle

- (void)cancelArtwork {
    self.artworkGeneration++;
    self.pendingImages = 0;
    self.downloadFailed = NO;
    [self.spinner stopAnimating];
    for (PPPlacementImage *view in @[self.backdrop, self.product, self.badge]) {
        [view cancel];
        view.hidden = YES;
    }
}

- (void)loadArtwork {
    PPBannerViewModel *banner = self.bannerModel;
    self.pendingImages = (banner.backgroundImageURL != nil) + (banner.sampleImageURL != nil) + (banner.badgeImageURL != nil);
    self.canvas.hidden = self.pendingImages == 0;
    [self updateRecovery];
    if (!self.pendingImages) return;
    self.canvas.backgroundColor = UIColor.ppSecondarySurface;
    [self.spinner startAnimating];
    self.canvas.accessibilityValue = kLang(@"Loading");
    if (self.pendingImages == 1 && !banner.backgroundImageURL) {
        self.backdrop.contentMode = UIViewContentModeScaleAspectFit;
        [self loadURL:banner.sampleImageURL ?: banner.badgeImageURL into:self.backdrop];
        return;
    }
    self.backdrop.contentMode = UIViewContentModeScaleAspectFill;
    [self loadURL:banner.backgroundImageURL into:self.backdrop];
    [self loadURL:banner.sampleImageURL into:self.product];
    [self loadURL:banner.badgeImageURL into:self.badge];
}

- (void)loadURL:(NSURL *)URL into:(PPPlacementImage *)view {
    if (!URL) return;
    view.hidden = NO;
    NSUInteger generation = self.artworkGeneration;
    __weak typeof(self) weakSelf = self;
    [view load:URL completion:^(UIImage *image) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) card = weakSelf;
            if (!card || generation != card.artworkGeneration || !card.pendingImages) return;
            if (!image) card.downloadFailed = YES;
            card.pendingImages -= 1;
            if (card.pendingImages) return;
            [card.spinner stopAnimating];
            card.canvas.accessibilityValue = card.downloadFailed ? kLang(@"Placement_FailedImage") : nil;
            card.canvas.hidden = !(card.backdrop.image || card.product.image || card.badge.image);
            [card updateRecovery];
            if ([card.delegate respondsToSelector:@selector(bannerCardCell:didChangeArtworkFailure:)]) {
                [card.delegate bannerCardCell:card didChangeArtworkFailure:card.downloadFailed];
            }
        });
    }];
}

- (void)updateRecovery {
    NSString *reason = self.downloadFailed ? kLang(@"Placement_FailedImage") :
        [PPFlagshipBannerCardCell reviewReasonForBanner:self.bannerModel];
    self.issueLabel.text = reason;
    self.recovery.hidden = !reason.length;
    self.remedy.hidden = !(self.downloadFailed || self.canManage);
    self.edit.hidden = !self.canManage || (reason.length && !self.downloadFailed);
    self.equalActions.active = !self.edit.hidden;
    [self.remedy setTitle:self.downloadFailed ? kLang(@"Retry") : kLang(@"Placement_Fix") forState:UIControlStateNormal];
    [self.remedy setImage:[UIImage systemImageNamed:self.downloadFailed ? @"arrow.clockwise" : @"pencil"] forState:UIControlStateNormal];
}

- (void)onRemedy {
    if (!self.downloadFailed) {
        [self onEdit];
        return;
    }
    [self cancelArtwork];
    [self loadArtwork];
    NSUInteger index = [self.visibleBanners indexOfObjectIdenticalTo:self.bannerModel];
    if (!self.strip.hidden && index != NSNotFound && index < [self.strip numberOfItemsInSection:0]) {
        [self.strip reloadItemsAtIndexPaths:@[[NSIndexPath indexPathForItem:index inSection:0]]];
    }
    if ([self.delegate respondsToSelector:@selector(bannerCardCell:didChangeArtworkFailure:)]) {
        [self.delegate bannerCardCell:self didChangeArtworkFailure:NO];
    }
}

#pragma mark - Filmstrip and actions

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.visibleBanners.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    PPPlacementThumbnail *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"placement.item" forIndexPath:indexPath];
    PPBannerViewModel *banner = self.visibleBanners[indexPath.item];
    NSUInteger index = [self.groupModel.childBanners indexOfObjectIdenticalTo:banner];
    [cell configure:banner number:(index == NSNotFound ? indexPath.item : (NSInteger)index) + 1 selected:banner == self.bannerModel];
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [collectionView deselectItemAtIndexPath:indexPath animated:NO];
    if (indexPath.item >= self.visibleBanners.count) return;
    PPBannerViewModel *banner = self.visibleBanners[indexPath.item];
    if (banner == self.bannerModel) return;
    if ([self.delegate respondsToSelector:@selector(bannerCardCell:didSelectBanner:)]) {
        [self.delegate bannerCardCell:self didSelectBanner:banner];
    }
}

- (void)onPreview {
    if (self.bannerModel && [self.delegate respondsToSelector:@selector(bannerCardCell:didTapPreviewForBanner:inGroup:)]) {
        [self.delegate bannerCardCell:self didTapPreviewForBanner:self.bannerModel inGroup:self.groupModel];
    }
}

- (void)onEdit {
    if (self.canManage && self.bannerModel && [self.delegate respondsToSelector:@selector(bannerCardCell:didTapEditForBanner:inGroup:)]) {
        [self.delegate bannerCardCell:self didTapEditForBanner:self.bannerModel inGroup:self.groupModel];
    }
}

- (void)onVisibility {
    if (self.canManage && self.bannerModel && [self.delegate respondsToSelector:@selector(bannerCardCell:didToggleActive:forBanner:inGroup:)]) {
        [self.delegate bannerCardCell:self didToggleActive:!self.groupModel.bannerViewVisible forBanner:self.bannerModel inGroup:self.groupModel];
    } else {
        [self onGroupMenu];
    }
}

- (void)onGroupMenu {
    if ([self.delegate respondsToSelector:@selector(bannerCardCell:showGroupMenuFrom:)]) {
        [self.delegate bannerCardCell:self showGroupMenuFrom:self.groupMenu];
    }
}

- (void)onAdd {
    if (self.canManage && [self.delegate respondsToSelector:@selector(bannerCardCellDidRequestAdd:)]) {
        [self.delegate bannerCardCellDidRequestAdd:self];
    }
}

- (void)onMore {
    if (self.bannerModel && [self.delegate respondsToSelector:@selector(bannerCardCell:didTapMoreOptionsForBanner:inGroup:sourceView:)]) {
        [self.delegate bannerCardCell:self didTapMoreOptionsForBanner:self.bannerModel inGroup:self.groupModel sourceView:self.more];
    }
}

@end
