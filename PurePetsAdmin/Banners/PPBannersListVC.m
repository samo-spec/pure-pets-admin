//
//  PPBannersListVC.m
//  PurePetsAdmin
//
//  Existing banner placements
//

#import "PPBannersListVC.h"
#import "PPFirebaseCompat.h"
#import "PPStaffAuth.h"
#import "PPBannersManager.h"
#import "MainBannerModel.h"
#import "PPBannerViewModel.h"
#import "PPFlagshipBannerCardCell.h"
#import "PPBannerLivePreviewVC.h"
#import "PPAddBannerViewController.h"
#import "PPDesignTokens.h"
#import "Language.h"
#import "Styling.h"
#import "PPAlertHelper.h"
#import "UIViewController+PPNavBar.h"
#import "PPHUD.h"
#import "PurePetsAdmin-Swift.h"

typedef NS_ENUM(NSInteger, PPBannerStatusFilter) {
    PPBannerStatusFilterAll = 0,
    PPBannerStatusFilterActive,
    PPBannerStatusFilterHidden
};

static NSString *PPPlacementKey(MainBannerModel *group) {
    return group.docID.length ? group.docID : group.bannerViewID;
}

static NSString *PPPlacementCount(NSUInteger count) {
    return [NSString stringWithFormat:kLang(@"Placement_Count"), (long)count];
}

static BOOL PPPlacementMatchesReview(PPBannerViewModel *before, PPBannerViewModel *after) {
    if (!before || !after) return NO;
    if (before == after) return YES;
    if (!before.bannerID.length || ![before.bannerID isEqualToString:after.bannerID]) return NO;
    NSMutableDictionary *oldContent = [before.toDictionary mutableCopy];
    NSMutableDictionary *newContent = [after.toDictionary mutableCopy];
    [oldContent removeObjectForKey:@"pannerTapsCount"];
    [newContent removeObjectForKey:@"pannerTapsCount"];
    return [oldContent isEqualToDictionary:newContent];
}

static BOOL PPPlacementAccessError(NSError *error) {
    return [error.domain isEqualToString:FIRFirestoreErrorDomain] &&
        (error.code == FIRFirestoreErrorCodePermissionDenied || error.code == FIRFirestoreErrorCodeUnauthenticated);
}

#pragma mark - Read-only group comparison

// The preview owns no manager and cannot update a group. It always receives
// the complete snapshot, even when only one child matched the search.
@interface PPPlacementComparison : UITableViewController
@property (nonatomic, strong) MainBannerModel *group;
@property (nonatomic, copy) NSString *placement;
@property (nonatomic, copy) void (^requestConfirmation)(void);
@property (nonatomic) BOOL comparing;
@end

@implementation PPPlacementComparison

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = kLang(@"Placement_VisibilityPreview");
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.tableView.backgroundColor = UIColor.ppBackground;
    self.tableView.tintColor = UIColor.ppAccentText;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                       target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:kLang(@"Placement_Continue")
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self action:@selector(proceed)];
    self.navigationItem.rightBarButtonItem.enabled = NO;
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)proceed {
    if (!self.comparing || self.isBeingDismissed) return;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [self dismissViewControllerAnimated:YES completion:self.requestConfirmation];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : self.group.childBanners.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return self.placement;
    return [NSString stringWithFormat:kLang(@"Placement_Affected"), (long)self.group.childBanners.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? kLang(@"Placement_PreviewExplanation") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"comparison"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"comparison"];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.textProperties.numberOfLines = 0;
    content.secondaryTextProperties.numberOfLines = 0;
    BOOL option = indexPath.section == 0;
    BOOL alternate = option ? indexPath.row == 1 : self.comparing;
    BOOL visible = alternate ? !self.group.bannerViewVisible : self.group.bannerViewVisible;
    NSString *state = visible ? kLang(@"Banners_Group_Active") : kLang(@"Banners_Group_Hidden");
    content.image = [UIImage systemImageNamed:visible ? @"eye" : @"eye.slash"];
    content.imageProperties.tintColor = visible ? UIColor.ppAccentText : UIColor.ppTextSecondary;
    BOOL selected = option && self.comparing == alternate;
    if (option) {
        content.text = !alternate ? kLang(@"Placement_Current") :
            (visible ? kLang(@"Placement_IfShown") : kLang(@"Placement_IfHidden"));
        content.secondaryText = state;
    } else {
        PPBannerViewModel *item = self.group.childBanners[indexPath.row];
        content.text = [NSString stringWithFormat:@"%ld · %@", (long)indexPath.row + 1,
                        [PPFlagshipBannerCardCell displayTitleForBanner:item]];
        content.secondaryText = item.onTapValue.length ?
            [NSString stringWithFormat:@"%@ · \u2068%@\u2069", state, item.onTapValue] : state;
    }
    cell.selectionStyle = option ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.accessibilityTraits = option ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
    if (selected) cell.accessibilityTraits |= UIAccessibilityTraitSelected;
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.contentConfiguration = content;
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 0 ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    self.comparing = indexPath.row == 1;
    self.navigationItem.rightBarButtonItem.enabled = self.comparing;
    [tableView reloadData];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, [tableView cellForRowAtIndexPath:indexPath]);
}

@end

#pragma mark - Placement library

@interface PPBannersListVC () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, PPFlagshipBannerCardDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISearchTextField *search;
@property (nonatomic, strong) UIButton *filterButton;
@property (nonatomic, strong) UIButton *primaryAddButton;
@property (nonatomic, strong) UIButton *reviewButton;
@property (nonatomic, strong) UIButton *resetButton;
@property (nonatomic, strong) UIStackView *summaryRow;
@property (nonatomic, strong) id<FIRListenerRegistration> bannersListener;
@property (nonatomic, copy) NSArray<MainBannerModel *> *allGroups;
@property (nonatomic, copy) NSArray<MainBannerModel *> *filteredGroups;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<PPBannerViewModel *> *> *matches;
@property (nonatomic, strong) NSMutableDictionary<NSString *, PPBannerViewModel *> *selections;
@property (nonatomic, strong) NSHashTable<PPBannerViewModel *> *failedImages;
@property (nonatomic, copy) NSString *staffUID;
@property (nonatomic, assign) NSInteger selectedHolderFilter;
@property (nonatomic, assign) PPBannerStatusFilter statusFilter;
@property (nonatomic, assign) NSUInteger observation;
@property (nonatomic, assign) BOOL loaded;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadFailed;
@property (nonatomic, assign) BOOL permissionDenied;
@property (nonatomic, assign) BOOL saving;
@end

@implementation PPBannersListVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.ppBackground;
    self.view.semanticContentAttribute = [Language semanticAttributeForCurrentLanguage];
    self.staffUID = [FIRAuth auth].currentUser.uid;
    self.allGroups = @[];
    self.filteredGroups = @[];
    self.failedImages = [NSHashTable weakObjectsHashTable];
    self.selections = [NSMutableDictionary dictionary];
    self.selectedHolderFilter = -1;
    [self setupLibrary];
    [self reloadBannersData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
    if (self.loaded && ![self hasGroupAccess]) [self revokeLibraryAccess];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (![previousTraitCollection.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) {
        [self updateSummaryLayout];
    }
}

- (void)dealloc { [_bannersListener remove]; }

- (UIButton *)iconButton:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.tintColor = UIColor.ppTextPrimary;
    button.backgroundColor = UIColor.ppSurface;
    button.layer.cornerRadius = 22;
    button.accessibilityLabel = label;
    [button.widthAnchor constraintEqualToConstant:44].active = YES;
    [button.heightAnchor constraintEqualToConstant:44].active = YES;
    if (action) [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIButton *)summaryButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tintColor = UIColor.ppAccentText;
    button.titleLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline] scaledFontForFont:[Styling fontBold:16]];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    NSLayoutConstraint *height = [button.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    height.priority = 999;
    height.active = YES;
    return button;
}

- (void)setupLibrary {
    UILabel *title = [UILabel new];
    title.text = kLang(@"Placement_Title");
    title.textAlignment = NSTextAlignmentCenter;
    title.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleTitle3] scaledFontForFont:[Styling fontBold:21]];
    title.adjustsFontForContentSizeCategory = YES;
    title.numberOfLines = 0;
    title.textColor = UIColor.ppTextPrimary;
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    UIButton *back = [self iconButton:@"chevron.backward" label:kLang(@"Back") action:@selector(onBackTapped)];
    self.primaryAddButton = [self iconButton:@"plus" label:kLang(@"Banners_Nav_NewBanner") action:@selector(onPrimaryAddTapped)];
    self.primaryAddButton.accessibilityIdentifier = @"placement.new";
    self.primaryAddButton.backgroundColor = UIColor.ppPrimary;
    self.primaryAddButton.tintColor = UIColor.whiteColor;
    UIStackView *nav = [[UIStackView alloc] initWithArrangedSubviews:@[back, title, self.primaryAddButton]];
    nav.alignment = UIStackViewAlignmentCenter;
    nav.spacing = 8;

    self.search = [UISearchTextField new];
    self.search.placeholder = kLang(@"Banners_Search_Placeholder");
    self.search.textAlignment = [Language alignmentForCurrentLanguage];
    self.search.backgroundColor = UIColor.ppSurface;
    self.search.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[Styling fontMedium:17]];
    self.search.adjustsFontForContentSizeCategory = YES;
    self.search.returnKeyType = UIReturnKeySearch;
    self.search.autocorrectionType = UITextAutocorrectionTypeNo;
    self.search.delegate = self;
    self.search.accessibilityIdentifier = @"placement.search";
    [self.search.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
    [self.search addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    self.filterButton = [self iconButton:@"slider.horizontal.3" label:kLang(@"Placement_Filters") action:NULL];
    self.filterButton.showsMenuAsPrimaryAction = YES;
    self.filterButton.accessibilityIdentifier = @"placement.filters";
    UIStackView *searchRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.search, self.filterButton]];
    searchRow.alignment = UIStackViewAlignmentCenter;
    searchRow.spacing = 10;

    self.reviewButton = [self summaryButton];
    self.reviewButton.showsMenuAsPrimaryAction = YES;
    self.reviewButton.accessibilityIdentifier = @"placement.review";
    self.resetButton = [self summaryButton];
    self.resetButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
    [self.resetButton addTarget:self action:@selector(clearFilters) forControlEvents:UIControlEventTouchUpInside];
    self.summaryRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.reviewButton, self.resetButton]];
    [self updateSummaryLayout];
    self.summaryRow.spacing = 6;
    self.summaryRow.hidden = YES;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[nav, searchRow, self.summaryRow]];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = 12;
    [header setCustomSpacing:2 afterView:searchRow];
    [self.view addSubview:header];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 440;
    self.tableView.selfSizingInvalidation = UITableViewSelfSizingInvalidationEnabledIncludingConstraints;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.tableView.contentInset = UIEdgeInsetsMake(10, 0, 20, 0);
    self.tableView.sectionHeaderTopPadding = 0;
    [self.tableView registerClass:PPFlagshipBannerCardCell.class forCellReuseIdentifier:PPFlagshipBannerCardCell.reuseIdentifier];
    UIRefreshControl *refresh = [UIRefreshControl new];
    [refresh addTarget:self action:@selector(reloadBannersData) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = refresh;
    [self.view addSubview:self.tableView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [self.tableView.widthAnchor constraintEqualToAnchor:safe.widthAnchor];
    width.priority = 999;
    NSLayoutConstraint *bottom = [self.tableView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
    bottom.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *keyboard = [self.tableView.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor];
    keyboard.priority = 998;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
        [header.leadingAnchor constraintEqualToAnchor:self.tableView.leadingAnchor constant:18],
        [header.trailingAnchor constraintEqualToAnchor:self.tableView.trailingAnchor constant:-18],
        [self.tableView.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.tableView.widthAnchor constraintLessThanOrEqualToConstant:720], width,
        [self.tableView.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [self.tableView.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        keyboard, bottom
    ]];
}

#pragma mark - Observation and permissions

- (BOOL)hasGroupAccess {
    PPStaffDoc *staff = [PPStaffAuth shared].cachedCurrentStaff;
    return self.staffUID.length && [self.staffUID isEqualToString:[FIRAuth auth].currentUser.uid] &&
        [self.staffUID isEqualToString:staff.uid] && staff.isActive && staff.canManageBannerGroups;
}

- (BOOL)canManage {
    return self.loaded && !self.loadFailed && !self.permissionDenied && !self.loading && !self.saving && [self hasGroupAccess];
}

- (void)revokeLibraryAccess {
    self.observation += 1;
    [self.bannersListener remove];
    self.bannersListener = nil;
    self.search.text = @"";
    [self.search resignFirstResponder];
    if (self.presentedViewController && !self.presentedViewController.isBeingDismissed) {
        [self dismissViewControllerAnimated:NO completion:nil];
    }
    self.allGroups = @[];
    [self.selections removeAllObjects];
    [self.failedImages removeAllObjects];
    self.permissionDenied = YES;
    self.loaded = self.loadFailed = self.loading = NO;
    [self.tableView.refreshControl endRefreshing];
    [self applyFilterAndReload];
}

- (void)reloadBannersData {
    if (self.saving) {
        [self.tableView.refreshControl endRefreshing];
        return;
    }
    [self.bannersListener remove];
    self.bannersListener = nil;
    self.observation += 1;
    NSUInteger observation = self.observation;
    BOOL authorized = [self hasGroupAccess];
    if (!authorized) {
        self.allGroups = @[];
        [self.selections removeAllObjects];
        [self.failedImages removeAllObjects];
        self.loaded = NO;
    }
    self.loading = YES;
    self.permissionDenied = self.loadFailed = NO;
    [self applyFilterAndReload];
    __weak typeof(self) weakSelf = self;
    if (!authorized) {
        [[PPStaffAuth shared] refreshCurrentStaff:^(PPStaffDoc *staff, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (weakSelf.observation != observation) return;
                if (!error && [weakSelf hasGroupAccess]) {
                    [weakSelf observe:observation];
                } else if (error && !PPPlacementAccessError(error)) {
                    weakSelf.loading = NO;
                    weakSelf.loadFailed = YES;
                    [weakSelf.tableView.refreshControl endRefreshing];
                    [weakSelf applyFilterAndReload];
                } else {
                    [weakSelf revokeLibraryAccess];
                }
            });
        }];
        return;
    }
    [self observe:observation];
}

- (void)observe:(NSUInteger)observation {
    __weak typeof(self) weakSelf = self;
    self.bannersListener = [[PPBannersManager sharedManager] observeAllBanner:^(NSArray<MainBannerModel *> *items, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) controller = weakSelf;
            if (!controller || observation != controller.observation) return;
            [controller.tableView.refreshControl endRefreshing];
            controller.loading = NO;
            if (![controller hasGroupAccess] || PPPlacementAccessError(error)) {
                [controller revokeLibraryAccess];
                return;
            }
            controller.loadFailed = error != nil;
            if (!error) {
                controller.loaded = YES;
                controller.allGroups = items ?: @[];
                [controller reconcileSelections];
            }
            [controller applyFilterAndReload];
        });
    }];
}

#pragma mark - Selection and search

- (NSString *)placementForGroup:(MainBannerModel *)group {
    return [NSString stringWithFormat:@"%@ · %@", [self holderNameString:group.bannerViewHolder],
            [self positionNameString:group.bannerViewPosition]];
}

- (MainBannerModel *)canonicalGroupForGroup:(MainBannerModel *)snapshot {
    if (!snapshot) return nil;
    NSString *key = PPPlacementKey(snapshot);
    if (!key.length) return nil;
    for (MainBannerModel *group in self.allGroups) {
        if ([PPPlacementKey(group) isEqualToString:key] && [group.bannerViewID isEqualToString:snapshot.bannerViewID]) return group;
    }
    return nil;
}

// An old callback may be resolved by stable ID, never by a previous row or index.
// Ambiguous legacy IDs can be inspected, but are never substituted on a refresh.
- (PPBannerViewModel *)currentBanner:(PPBannerViewModel *)old inGroup:(MainBannerModel *)group {
    if (!old) return nil;
    if ([group.childBanners containsObject:old]) return old;
    if (!old.bannerID.length) return nil;
    PPBannerViewModel *match = nil;
    for (PPBannerViewModel *item in group.childBanners) {
        if (![item.bannerID isEqualToString:old.bannerID]) continue;
        if (match) return nil;
        match = item;
    }
    return match;
}

- (void)reconcileSelections {
    NSMutableDictionary *next = [NSMutableDictionary dictionary];
    for (MainBannerModel *group in self.allGroups) {
        NSString *key = PPPlacementKey(group);
        PPBannerViewModel *choice = [self currentBanner:self.selections[key] inGroup:group] ?: group.childBanners.firstObject;
        if (choice) next[key] = choice;
    }
    self.selections = next;
    [self.failedImages removeAllObjects];
}

- (BOOL)hasFilters {
    return self.selectedHolderFilter != -1 || self.statusFilter != PPBannerStatusFilterAll ||
        [self.search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}

- (void)searchChanged {
    [self applyFilterAndReload];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)clearFilters {
    self.search.text = @"";
    self.selectedHolderFilter = -1;
    self.statusFilter = PPBannerStatusFilterAll;
    [self searchChanged];
}

- (void)applyFilterAndReload {
    NSString *query = [self.search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray *result = [NSMutableArray array];
    NSMutableDictionary *matches = [NSMutableDictionary dictionary];
    NSInteger total = 0, active = 0, found = 0;
    for (MainBannerModel *group in self.allGroups) {
        total += group.childBanners.count;
        if (group.bannerViewVisible) active += group.childBanners.count;
        if (self.selectedHolderFilter != -1 && self.selectedHolderFilter != group.bannerViewHolder) continue;
        if (self.statusFilter == PPBannerStatusFilterActive && !group.bannerViewVisible) continue;
        if (self.statusFilter == PPBannerStatusFilterHidden && group.bannerViewVisible) continue;

        NSArray<PPBannerViewModel *> *visible = group.childBanners;
        if (query.length && ![group.bannerViewID localizedCaseInsensitiveContainsString:query] &&
            ![group.docID localizedCaseInsensitiveContainsString:query] &&
            ![[self placementForGroup:group] localizedCaseInsensitiveContainsString:query]) {
            NSMutableArray *children = [NSMutableArray array];
            for (PPBannerViewModel *item in group.childBanners) {
                if ([item.titleTextEn localizedCaseInsensitiveContainsString:query] ||
                    [item.titleTextAr localizedCaseInsensitiveContainsString:query] ||
                    [item.descTextEn localizedCaseInsensitiveContainsString:query] ||
                    [item.descTextAr localizedCaseInsensitiveContainsString:query] ||
                    [item.bannerID localizedCaseInsensitiveContainsString:query] ||
                    [item.onTapValue localizedCaseInsensitiveContainsString:query]) {
                    [children addObject:item];
                }
            }
            if (!children.count) continue;
            visible = children;
        }
        [result addObject:group];
        matches[PPPlacementKey(group)] = visible;
        found += visible.count;
    }
    self.matches = matches;
    self.filteredGroups = result;
    self.primaryAddButton.enabled = self.canManage;
    self.search.enabled = self.filterButton.enabled = !self.permissionDenied;
    [self updateFilterMenuWithTotal:total active:active];
    self.resetButton.hidden = !self.hasFilters || self.permissionDenied;
    NSString *reset = [NSString stringWithFormat:@"%@ · %@", [NSString stringWithFormat:kLang(@"Banners_Search_Count_Format"), (long)found],
                       kLang(@"Reset")];
    [self.resetButton setTitle:reset forState:UIControlStateNormal];
    [self updateReviewMenu];
    [self.tableView reloadData];
}

- (void)updateFilterMenuWithTotal:(NSInteger)total active:(NSInteger)active {
    __weak typeof(self) weakSelf = self;
    NSMutableArray *places = [NSMutableArray array];
    for (NSNumber *number in @[@(-1), @(PPBannerHolderMainView), @(PPBannerHolderAccessoriesView),
                               @(PPBannerHolderFoodView), @(PPBannerHolderAdsView), @(PPBannerHolderVetsView)]) {
        NSInteger holder = number.integerValue;
        NSString *title = holder == -1 ? kLang(@"Banners_Screen_All") : [self holderNameString:(PPBannerHolder)holder];
        UIImage *icon = holder == -1 ? nil : [UIImage systemImageNamed:[self holderIconName:(PPBannerHolder)holder]];
        UIAction *item = [UIAction actionWithTitle:title image:icon identifier:nil handler:^(__kindof UIAction *action) {
            weakSelf.selectedHolderFilter = holder;
            [weakSelf searchChanged];
        }];
        item.state = self.selectedHolderFilter == holder ? UIMenuElementStateOn : UIMenuElementStateOff;
        [places addObject:item];
    }
    NSArray *labels = @[kLang(@"Banners_KPI_Total"), kLang(@"Banners_Stat_Visible"), kLang(@"Banners_Stat_Hidden")];
    NSArray *counts = @[@(total), @(active), @(total - active)];
    NSMutableArray *visibility = [NSMutableArray array];
    for (NSInteger i = 0; i < labels.count; i++) {
        NSString *title = [NSString stringWithFormat:@"%@ · %@", labels[i], counts[i]];
        UIAction *item = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(__kindof UIAction *action) {
            weakSelf.statusFilter = (PPBannerStatusFilter)i;
            [weakSelf searchChanged];
        }];
        item.state = self.statusFilter == i ? UIMenuElementStateOn : UIMenuElementStateOff;
        [visibility addObject:item];
    }
    UIMenu *byPlacement = [UIMenu menuWithTitle:kLang(@"Placement_Title") image:nil identifier:nil
                                       options:UIMenuOptionsDisplayInline children:places];
    UIMenu *byState = [UIMenu menuWithTitle:kLang(@"Placement_GroupVisibility") image:nil identifier:nil
                                   options:UIMenuOptionsDisplayInline children:visibility];
    NSString *groupCount = [NSString stringWithFormat:@"%@ · %ld", kLang(@"Banners_Stat_Groups"), (long)self.allGroups.count];
    UIAction *create = [UIAction actionWithTitle:groupCount image:[UIImage systemImageNamed:@"plus"] identifier:nil
                                        handler:^(__kindof UIAction *action) { [weakSelf onPrimaryAddTapped]; }];
    if (!self.canManage) create.attributes = UIMenuElementAttributesDisabled;
    self.filterButton.menu = [UIMenu menuWithChildren:@[byPlacement, byState, create]];
    self.filterButton.tintColor = self.selectedHolderFilter != -1 || self.statusFilter != PPBannerStatusFilterAll
        ? UIColor.ppAccentText : UIColor.ppTextPrimary;
}

- (void)updateReviewMenu {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIAction *> *issues = [NSMutableArray array];
    for (MainBannerModel *group in self.filteredGroups) {
        NSArray *visible = self.matches[PPPlacementKey(group)];
        for (PPBannerViewModel *banner in visible) {
            NSString *reason = [self.failedImages containsObject:banner] ? kLang(@"Placement_FailedImage") :
                [PPFlagshipBannerCardCell reviewReasonForBanner:banner];
            if (!reason.length) continue;
            NSUInteger ordinal = [group.childBanners indexOfObjectIdenticalTo:banner] + 1;
            NSString *title = [NSString stringWithFormat:@"%@ · %ld · %@", [self placementForGroup:group], (long)ordinal,
                               [PPFlagshipBannerCardCell displayTitleForBanner:banner]];
            UIAction *action = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"exclamationmark.circle"]
                                              identifier:nil handler:^(__kindof UIAction *item) {
                [weakSelf revealBanner:banner inGroup:group];
            }];
            action.subtitle = reason;
            [issues addObject:action];
        }
    }
    self.reviewButton.hidden = !issues.count;
    self.reviewButton.menu = issues.count ? [UIMenu menuWithChildren:issues] : nil;
    [self.reviewButton setTitle:[NSString stringWithFormat:kLang(@"Placement_ReviewCount"), (long)issues.count]
                      forState:UIControlStateNormal];
    self.summaryRow.hidden = self.reviewButton.hidden && self.resetButton.hidden;
}

- (void)updateSummaryLayout {
    self.summaryRow.axis = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory)
        ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
}

- (void)revealBanner:(PPBannerViewModel *)item inGroup:(MainBannerModel *)snapshot {
    MainBannerModel *group = [self canonicalGroupForGroup:snapshot];
    PPBannerViewModel *banner = [self currentBanner:item inGroup:group];
    if (!banner || ![self.matches[PPPlacementKey(group)] containsObject:banner]) return;
    NSUInteger row = [self.filteredGroups indexOfObjectIdenticalTo:group];
    if (row == NSNotFound) return;
    self.selections[PPPlacementKey(group)] = banner;
    [self.search resignFirstResponder];
    NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:1];
    [self.tableView reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
    [self.tableView scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionTop animated:!UIAccessibilityIsReduceMotionEnabled()];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [PPFlagshipBannerCardCell displayTitleForBanner:banner]);
}

#pragma mark - Library rows

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return self.filteredGroups.count;
    return self.loading || self.loadFailed || self.permissionDenied || self.filteredGroups.count == 0 ? 1 : 0;
}

- (UITableViewCell *)stateCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    NSString *icon;
    if (self.loading) {
        icon = @"arrow.triangle.2.circlepath";
        content.text = kLang(@"Loading");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (self.permissionDenied || self.loadFailed) {
        icon = self.permissionDenied ? @"lock" : @"exclamationmark.icloud";
        content.text = self.permissionDenied ? kLang(@"Placement_Denied") :
            (![self hasGroupAccess] ? kLang(@"Placement_NoConnection") :
             (self.allGroups.count ? kLang(@"Placement_Stale") : kLang(@"Placement_Unavailable")));
        content.secondaryText = kLang(@"Retry");
    } else if (self.hasFilters) {
        icon = @"magnifyingglass";
        content.text = kLang(@"Banners_Empty_Filtered_Title");
        content.secondaryText = kLang(@"Banners_Search_Reset");
    } else {
        icon = @"photo.on.rectangle";
        content.text = kLang(@"Banners_Empty_Title");
        content.secondaryText = kLang(@"Banners_Nav_NewBanner");
    }
    content.image = [UIImage systemImageNamed:icon];
    content.imageProperties.tintColor = UIColor.ppAccentText;
    content.textProperties.numberOfLines = content.secondaryTextProperties.numberOfLines = 0;
    content.secondaryTextProperties.color = UIColor.ppAccentText;
    cell.contentConfiguration = content;
    cell.backgroundColor = UIColor.clearColor;
    if (!self.loading) cell.accessibilityTraits |= UIAccessibilityTraitButton;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) return [self stateCell];
    PPFlagshipBannerCardCell *cell = [tableView dequeueReusableCellWithIdentifier:PPFlagshipBannerCardCell.reuseIdentifier
                                                                  forIndexPath:indexPath];
    MainBannerModel *group = self.filteredGroups[indexPath.row];
    NSString *key = PPPlacementKey(group);
    NSArray *visible = self.matches[key];
    PPBannerViewModel *selected = self.selections[key];
    NSString *count = visible.count == group.childBanners.count ? PPPlacementCount(visible.count) :
        [NSString stringWithFormat:kLang(@"Placement_Matching"), (long)visible.count, (long)group.childBanners.count];
    NSString *subtitle = [NSString stringWithFormat:@"%@ · %@", count, [self transitionNameString:group.bannerViewTransaction]];
    cell.delegate = self;
    [cell configureWithGroup:group visibleBanners:visible selected:selected placement:[self placementForGroup:group]
                     subtitle:subtitle canManage:self.canManage];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (indexPath.section == 0) {
        if (self.loading) return;
        if (self.loadFailed || self.permissionDenied) [self reloadBannersData];
        else if (self.hasFilters) [self clearFilters];
        else [self onPrimaryAddTapped];
        return;
    }
    PPFlagshipBannerCardCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    if (cell.bannerModel && self.canManage) [self openBannerEditorForBanner:cell.bannerModel inGroup:cell.groupModel];
}

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didSelectBanner:(PPBannerViewModel *)banner {
    if (![self.tableView indexPathForCell:cell]) return;
    NSString *key = PPPlacementKey(cell.groupModel);
    if (![self.matches[key] containsObject:banner]) return;
    self.selections[key] = banner;
    [cell selectBanner:banner];
    [self resizePlacement];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [PPFlagshipBannerCardCell displayTitleForBanner:banner]);
}

- (void)resizePlacement {
    [UIView performWithoutAnimation:^{
        [self.tableView beginUpdates];
        [self.tableView endUpdates];
    }];
}

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didChangeArtworkFailure:(BOOL)failed {
    if (![self.tableView indexPathForCell:cell] || !cell.bannerModel) return;
    BOOL changed = [self.failedImages containsObject:cell.bannerModel] != failed;
    if (failed) [self.failedImages addObject:cell.bannerModel];
    else [self.failedImages removeObject:cell.bannerModel];
    if (changed) [self updateReviewMenu];
    if (changed || failed) [self resizePlacement];
}

#pragma mark - Navigation

- (void)onBackTapped {
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];

    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else if (![self pp_dismissWorkflowRouteIfPossible]) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)showSheet:(UIAlertController *)sheet from:(UIView *)source {
    if (self.presentedViewController) return;
    [self.search resignFirstResponder];
    [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Common_Cancel") style:UIAlertActionStyleCancel handler:nil]];
    UIView *anchor = source.window ? source : self.primaryAddButton;
    sheet.popoverPresentationController.sourceView = anchor;
    sheet.popoverPresentationController.sourceRect = anchor.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (BOOL)authorizeAction {
    if (![self hasGroupAccess]) {
        [self revokeLibraryAccess];
        return NO;
    }
    if (self.loadFailed || self.loading) {
        [PPHUD showError:kLang(@"Error") subtitle:kLang(@"Placement_Unavailable")];
        return NO;
    }
    return self.canManage;
}

- (void)showConflict {
    [PPHUD showError:kLang(@"Error") subtitle:kLang(@"Banners_Group_Conflict")];
}

- (void)openEditor:(PPEditMode)mode group:(MainBannerModel *)snapshot banner:(PPBannerViewModel *)item {
    if (![self authorizeAction]) return;
    MainBannerModel *group = [self canonicalGroupForGroup:snapshot];
    PPBannerViewModel *banner = [self currentBanner:item inGroup:group];
    if ((mode != PPEditModeNewGroup && !group) || (mode == PPEditModeBannerOnly && !banner)) {
        [self showConflict];
        return;
    }
    [self.search resignFirstResponder];
    PPAddBannerViewController *vc = [[PPAddBannerViewController alloc] initWithEditMode:mode group:group banner:banner];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)openBannerEditorForBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group {
    [self openEditor:PPEditModeBannerOnly group:group banner:banner];
}

- (void)onPrimaryAddTapped {
    if (![self authorizeAction]) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:kLang(@"Banners_Nav_NewBanner")
                                                                   message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    if (self.allGroups.count) {
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Banners_Nav_AddBannerToGroup") style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) { [weakSelf showGroupPickerForAddingBanner]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Banners_Nav_CreateGroup") style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *action) {
        [weakSelf openEditor:PPEditModeNewGroup group:nil banner:nil];
    }]];
    [self showSheet:sheet from:self.primaryAddButton];
}

- (void)showGroupPickerForAddingBanner {
    if (![self authorizeAction]) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:kLang(@"Banners_Nav_AddBannerToGroup")
                                                                   message:kLang(@"Placement_ChooseGroup")
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (MainBannerModel *group in self.allGroups) {
        NSString *title = [NSString stringWithFormat:@"%@ · %@", [self placementForGroup:group], group.bannerViewID];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf openEditor:PPEditModeAddBannerToGroup group:group banner:nil];
        }]];
    }
    [self showSheet:sheet from:self.primaryAddButton];
}

- (void)bannerCardCellDidRequestAdd:(PPFlagshipBannerCardCell *)cell {
    [self openEditor:PPEditModeAddBannerToGroup group:cell.groupModel banner:nil];
}

#pragma mark - Banner actions

- (void)previewBanner:(PPBannerViewModel *)item group:(MainBannerModel *)snapshot {
    if (![self hasGroupAccess]) { [self revokeLibraryAccess]; return; }
    MainBannerModel *group = [self canonicalGroupForGroup:snapshot];
    PPBannerViewModel *banner = [self currentBanner:item inGroup:group];
    if (!banner) { [self showConflict]; return; }
    [self.search resignFirstResponder];
    PPBannerLivePreviewVC *preview = [[PPBannerLivePreviewVC alloc] initWithBanner:banner group:group];
    __weak typeof(self) weakSelf = self;
    preview.onEditRequested = ^(PPBannerViewModel *child, MainBannerModel *parent) {
        [weakSelf openBannerEditorForBanner:child inGroup:parent];
    };
    [self presentViewController:preview animated:YES completion:nil];
}

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didTapPreviewForBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group {
    [self previewBanner:banner group:group];
}

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didTapEditForBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group {
    [self openBannerEditorForBanner:banner inGroup:group];
}

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didTapMoreOptionsForBanner:(PPBannerViewModel *)banner
               inGroup:(MainBannerModel *)group sourceView:(UIView *)sourceView {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[PPFlagshipBannerCardCell displayTitleForBanner:banner]
                                                                   message:[self placementForGroup:group]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Banners_Action_Preview") style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *action) { [weakSelf previewBanner:banner group:group]; }]];
    if (self.canManage) {
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Banners_Action_Edit") style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) { [weakSelf openBannerEditorForBanner:banner inGroup:group]; }]];
        if (self.onHomeDraftRequested) {
            [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"CampaignStudio_copyToHome") style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction *action) {
                __strong typeof(weakSelf) owner = weakSelf;
                if (![owner authorizeAction] || !owner.onHomeDraftRequested) return;
                MainBannerModel *current = [owner canonicalGroupForGroup:group];
                PPBannerViewModel *child = [owner currentBanner:banner inGroup:current];
                NSString *groupID = current.docID.length ? current.docID : current.bannerViewID;
                if (!child || !groupID.length) { [owner showConflict]; return; }
                owner.onHomeDraftRequested(groupID, child.bannerID ?: @"");
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Banners_Action_Duplicate") style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) { [weakSelf duplicateBanner:banner inGroup:group]; }]];
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Banners_Delete") style:UIAlertActionStyleDestructive
                                               handler:^(UIAlertAction *action) { [weakSelf confirmDeleteBanner:banner inGroup:group]; }]];
    }
    [self showSheet:sheet from:sourceView];
}

#pragma mark - Group actions

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell showGroupMenuFrom:(UIView *)sourceView {
    MainBannerModel *group = [self canonicalGroupForGroup:cell.groupModel];
    if (!group) { [self showConflict]; return; }
    NSString *detail = [NSString stringWithFormat:@"%@ · %@\n%@", [self placementForGroup:group],
                        PPPlacementCount(group.childBanners.count), group.bannerViewID];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:kLang(@"Group Settings") message:detail
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    if (self.canManage) {
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Add banner to group") style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) {
            [weakSelf openEditor:PPEditModeAddBannerToGroup group:group banner:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Edit Banner Group") style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) {
            [weakSelf openEditor:PPEditModeGroupOnly group:group banner:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Placement_VisibilityPreview") style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) { [weakSelf compareGroup:group]; }]];
        [sheet addAction:[UIAlertAction actionWithTitle:kLang(@"Placement_DeleteGroup") style:UIAlertActionStyleDestructive
                                               handler:^(UIAlertAction *action) { [weakSelf confirmDeleteGroup:group]; }]];
    }
    [self showSheet:sheet from:sourceView];
}

- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didToggleActive:(BOOL)active
             forBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group {
    // The old chip toggled the whole group. A tap now opens a read-only comparison.
    [self compareGroup:group];
}

- (void)compareGroup:(MainBannerModel *)snapshot {
    if (![self authorizeAction]) return;
    MainBannerModel *group = [self canonicalGroupForGroup:snapshot];
    if (!group) { [self showConflict]; return; }
    [self.search resignFirstResponder];
    PPPlacementComparison *sheet = [[PPPlacementComparison alloc] initWithStyle:UITableViewStyleInsetGrouped];
    sheet.group = group;
    sheet.placement = [NSString stringWithFormat:@"%@ · %@", [self placementForGroup:group], group.bannerViewID];
    __weak typeof(self) weakSelf = self;
    sheet.requestConfirmation = ^{ [weakSelf confirmVisibilityForGroup:group]; };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:sheet];
    navigation.navigationBar.tintColor = UIColor.ppAccentText;
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    navigation.sheetPresentationController.detents = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory)
        ? @[UISheetPresentationControllerDetent.largeDetent]
        : @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
    navigation.sheetPresentationController.prefersGrabberVisible = YES;
    [self presentViewController:navigation animated:YES completion:nil];
}

// Validate the scope that was shown to the operator, not just the visible rows.
// Tap counters may refresh without changing the scope.
- (MainBannerModel *)unchangedGroup:(MainBannerModel *)snapshot {
    MainBannerModel *current = [self canonicalGroupForGroup:snapshot];
    if (!current || current.bannerViewVisible != snapshot.bannerViewVisible ||
        current.bannerViewHolder != snapshot.bannerViewHolder || current.bannerViewPosition != snapshot.bannerViewPosition ||
        current.bannerViewTransaction != snapshot.bannerViewTransaction ||
        current.childBanners.count != snapshot.childBanners.count) return nil;
    if (current == snapshot) return current;
    for (NSUInteger index = 0; index < current.childBanners.count; index++) {
        PPBannerViewModel *before = snapshot.childBanners[index];
        PPBannerViewModel *after = current.childBanners[index];
        if (!PPPlacementMatchesReview(before, after)) return nil;
    }
    return current;
}

- (void)confirmVisibilityForGroup:(MainBannerModel *)group {
    if (![self authorizeAction]) return;
    if (![self unchangedGroup:group]) { [self showConflict]; return; }
    BOOL enabled = !group.bannerViewVisible;
    NSString *title = enabled ? kLang(@"Banners_Show_Group") : kLang(@"Banners_Hide_Group");
    NSString *message = [NSString stringWithFormat:kLang(@"Placement_ConfirmVisibility"),
                         [self placementForGroup:group], group.bannerViewID, (long)group.childBanners.count];
    __weak typeof(self) weakSelf = self;
    [PPAlertHelper showConfirmationIn:self title:title subtitle:message placeholder:nil confirmButton:title
                         cancelButton:kLang(@"Common_Cancel") confirmBlock:^{
        __strong typeof(weakSelf) controller = weakSelf;
        if (![controller authorizeAction]) return;
        MainBannerModel *current = [controller unchangedGroup:group];
        if (!current) { [controller showConflict]; return; }
        [controller beginWrite:kLang(@"Placement_Updating")];
        [[PPBannersManager sharedManager] setVisibility:enabled forGroup:current completion:^(NSError *error) {
            [weakSelf finishWrite:error message:kLang(@"Banners_Visibility_Changed")];
        }];
    } cancelBlock:^{}];
}

- (void)confirmDeleteGroup:(MainBannerModel *)group {
    NSString *message = [NSString stringWithFormat:kLang(@"Placement_ConfirmDeleteGroup"),
                         [self placementForGroup:group], group.bannerViewID, (long)group.childBanners.count];
    __weak typeof(self) weakSelf = self;
    [PPAlertHelper showDestructiveConfirmationIn:self title:kLang(@"Placement_DeleteGroup") subtitle:message
                                   confirmButton:kLang(@"Common_Delete") cancelButton:kLang(@"Common_Cancel") icon:nil
                                    confirmBlock:^(NSString *text, BOOL didConfirm) {
        if (!didConfirm) return;
        __strong typeof(weakSelf) controller = weakSelf;
        if (![controller authorizeAction]) return;
        MainBannerModel *current = [controller unchangedGroup:group];
        if (!current) { [controller showConflict]; return; }
        [controller beginWrite:kLang(@"Deleting")];
        [[PPBannersManager sharedManager] deleteBannerGroup:current completion:^(NSError *error) {
            [weakSelf finishWrite:error message:kLang(@"Placement_GroupDeleted")];
        }];
    } cancelBlock:^{}];
}

- (void)confirmDeleteBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group {
    NSString *message = [NSString stringWithFormat:@"%@ · %@\n%@", [self placementForGroup:group],
                         [PPFlagshipBannerCardCell displayTitleForBanner:banner], kLang(@"Banners_Confirm_Delete_Message")];
    __weak typeof(self) weakSelf = self;
    [PPAlertHelper showDestructiveConfirmationIn:self title:kLang(@"Banners_Confirm_Delete_Title") subtitle:message
                                   confirmButton:kLang(@"Common_Delete") cancelButton:kLang(@"Common_Cancel") icon:nil
                                    confirmBlock:^(NSString *text, BOOL didConfirm) {
        if (!didConfirm) return;
        __strong typeof(weakSelf) controller = weakSelf;
        if (![controller authorizeAction]) return;
        MainBannerModel *current = [controller canonicalGroupForGroup:group];
        PPBannerViewModel *child = [controller currentBanner:banner inGroup:current];
        if (!PPPlacementMatchesReview(banner, child)) { [controller showConflict]; return; }
        [controller beginWrite:kLang(@"Deleting")];
        [[PPBannersManager sharedManager] deleteChildBanner:child inGroup:current completion:^(NSError *error) {
            [weakSelf finishWrite:error message:kLang(@"Banners_Deleted_Subtitle")];
        }];
    } cancelBlock:^{}];
}

- (void)duplicateBanner:(PPBannerViewModel *)item inGroup:(MainBannerModel *)group {
    if (![self authorizeAction]) return;
    MainBannerModel *canonicalGroup = [self canonicalGroupForGroup:group];
    PPBannerViewModel *banner = [self currentBanner:item inGroup:canonicalGroup];
    if (!PPPlacementMatchesReview(item, banner)) { [self showConflict]; return; }
    PPBannerViewModel *copy = [[PPBannerViewModel alloc] initWithTitleEn:[NSString stringWithFormat:kLang(@"Placement_CopyTitleEn"), banner.titleTextEn ?: @""]
                                                                titleAr:[NSString stringWithFormat:kLang(@"Placement_CopyTitleAr"), banner.titleTextAr ?: @""]
                                                             descTextEn:banner.descTextEn ?: @""
                                                             descTextAr:banner.descTextAr ?: @""
                                                               postDate:[NSDate date]
                                                     backgroundImageURL:banner.backgroundImageURL
                                                         sampleImageURL:banner.sampleImageURL
                                                          badgeImageURL:banner.badgeImageURL
                                                            onTapAction:banner.onTapAction
                                                              textStyle:banner.pannerTextStyle
                                                             onTapValue:banner.onTapValue
                                                               bannerID:[[NSUUID UUID] UUIDString]];
    __weak typeof(self) weakSelf = self;
    copy.gradientPresetIndex = banner.gradientPresetIndex;
    copy.validityDuration = [banner.validityDuration copy];
    copy.expirationDate = copy.validityDuration
        ? [NSCalendar.currentCalendar dateByAddingComponents:copy.validityDuration toDate:copy.postDate options:0]
        : banner.expirationDate;
    [self beginWrite:kLang(@"Saving")];
    [[PPBannersManager sharedManager] addBanner:copy toGroup:canonicalGroup completion:^(NSError *error) {
        [weakSelf finishWrite:error message:kLang(@"Placement_Duplicated")];
    }];
}

- (void)beginWrite:(NSString *)message {
    self.saving = YES;
    self.primaryAddButton.enabled = NO;
    [PPHUD showIndeterminateIn:self.view title:message subtitle:nil];
}

- (void)finishWrite:(NSError *)error message:(NSString *)message {
    self.saving = NO;
    [PPHUD dismiss];
    if (![self hasGroupAccess] || PPPlacementAccessError(error)) {
        [self revokeLibraryAccess];
        return;
    }
    if (error) {
        NSString *message = [error.domain isEqualToString:@"PPBannersManager"] && error.code == 409
            ? kLang(@"Banners_Group_Conflict") : kLang(@"Placement_WriteError");
        [PPHUD showError:kLang(@"Error") subtitle:message];
    }
    else [PPHUD showSuccess:kLang(@"Updated") subtitle:message];
    [self applyFilterAndReload];
}

#pragma mark - Helper Names & Icons

- (NSString *)holderNameString:(PPBannerHolder)holder {
    switch (holder) {
        case PPBannerHolderMainView:        return kLang(@"Main");
        case PPBannerHolderAccessoriesView: return kLang(@"Accessories");
        case PPBannerHolderAdsView:         return kLang(@"Ads");
        case PPBannerHolderFoodView:        return kLang(@"Food");
        case PPBannerHolderVetsView:        return kLang(@"Vets");
    }
    return kLang(@"Main");
}

- (NSString *)holderIconName:(PPBannerHolder)holder {
    switch (holder) {
        case PPBannerHolderMainView:        return @"house.fill";
        case PPBannerHolderAccessoriesView: return @"bag.fill";
        case PPBannerHolderAdsView:         return @"megaphone.fill";
        case PPBannerHolderFoodView:        return @"takeoutbag.and.cup.and.straw.fill";
        case PPBannerHolderVetsView:        return @"cross.case.fill";
    }
    return @"house.fill";
}

- (NSString *)positionNameString:(PPBannerPosition)pos {
    switch (pos) {
        case PPBannerPositionTop:    return kLang(@"Top");
        case PPBannerPositionCenter: return kLang(@"Center");
        case PPBannerPositionBottom: return kLang(@"Bottom");
    }
    return kLang(@"Top");
}

- (NSString *)transitionNameString:(PPBannerTransaction)tr {
    switch (tr) {
        case PPBannerTransactionScroll:  return kLang(@"Banners_Transition_Scroll");
        case PPBannerTransactionFade:    return kLang(@"Banners_Transition_Fade");
        case PPBannerTransactionReplace: return kLang(@"Banners_Transition_Replace");
    }
    return kLang(@"Banners_Transition_Scroll");
}

@end
