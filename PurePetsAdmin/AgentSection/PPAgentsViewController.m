#import "PPAgentsViewController.h"
#import "PPAgentEditorViewController.h"
#import "PPAgentModel.h"
#import "PPStaffAuth.h"
#import "PPHUD.h"
#import "Language.h"
#import "Styling.h"
@import Firebase;
@import FirebaseFirestore;
@import FirebaseAuth;

static NSString *const kAgentCellID = @"AgentCell";

@interface PPAgentsViewController ()
@property (nonatomic, strong) NSArray<PPAgentModel *> *agents;
@property (nonatomic, strong) NSArray<PPAgentModel *> *filteredAgents;
@property (nonatomic, assign) BOOL didPrepareEntrance;
@property (nonatomic, strong) UIView *heroHeaderView;
@property (nonatomic, strong) UILabel *activeCount;
@property (nonatomic, strong) UILabel *branchCount;
@property (nonatomic, strong) UILabel *stateLabel;
@property (nonatomic, strong) UIButton *stateAction;
@property (nonatomic, strong) UIStackView *stateStack;
@property (nonatomic, strong) UISegmentedControl *statusFilter;
@property (nonatomic, assign) BOOL hasLoadedAgents;
@property (nonatomic, assign) BOOL loadFailed;
@property (nonatomic, assign) BOOL hasAccess;
@property (nonatomic, strong) UILabel *heroCountLabel;
@property (nonatomic, assign) BOOL canManage;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) id listenerRegistration;
@end

@implementation PPAgentsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self evaluatePermissions];
    [self setupNavigation];
    [self setupTableView];
    if (self.hasAccess) [self startListening];
}

- (void)setupNavigation {
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.title = kLang(@"Agents_Title");
    
    if (self.canManage) {
        UIBarButtonItem *addButton = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(didTapAdd)];
        self.navigationItem.rightBarButtonItem = addButton;
        PPCommandCenterNavigationItemsDidChange(self);
    }
}

- (void)setupTableView {
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:kAgentCellID];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = PPSpace4XL;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchResultsUpdater = self;
    self.searchController.searchBar.placeholder = kLang(@"Agents_Search");
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self buildWorkspace];
    self.definesPresentationContext = YES;
}

- (void)evaluatePermissions {
    BOOL hasView = [[PPStaffAuth shared].cachedCurrentStaff hasPermission:kStaffPermAgentsView];
    BOOL hasManage = [[PPStaffAuth shared].cachedCurrentStaff hasPermission:kStaffPermAgentsManage];
    self.canManage = hasManage;
    self.hasAccess = hasView || hasManage;
    if (!self.hasAccess) {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (void)startListening {
    PPweakify(self);
    FIRQuery *query = [[[FIRFirestore firestore] collectionWithPath:kPPAgentsCol]
                       queryOrderedByField:@"createdAt" descending:YES];
    self.listenerRegistration = [query addSnapshotListener:^(FIRQuerySnapshot *snapshot, NSError *error) {
        PPstrongify(self);
        if (error) {
            self.loadFailed = YES;
            [self updateHero];
            return;
        }
        self.hasLoadedAgents = YES;
        self.loadFailed = NO;
        NSMutableArray *items = [NSMutableArray array];
        for (FIRDocumentSnapshot *doc in snapshot.documents) {
            PPAgentModel *agent = [PPAgentModel fromDictionary:doc.data withID:doc.documentID];
            if (agent) [items addObject:agent];
        }
        self.agents = items.copy;
        [self applyFilter];
    }];
}

- (void)applyFilter {
    NSString *q = [[self.searchController.searchBar.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    NSInteger status = self.statusFilter.selectedSegmentIndex;
    NSMutableArray *filtered = [NSMutableArray array];
    for (PPAgentModel *a in self.agents) {
        if ((status == 1 && !a.isActive) || (status == 2 && a.isActive)) continue;
        if (q.length && !([a.nameEn.lowercaseString containsString:q] || [a.nameAr.lowercaseString containsString:q] ||
            [a.uid.lowercaseString containsString:q] || [a.email.lowercaseString containsString:q] ||
            [a.phone containsString:q] || [a.branchNameAr.lowercaseString containsString:q] ||
            [a.branchNameEn.lowercaseString containsString:q])) continue;
        [filtered addObject:a];
    }
    self.filteredAgents = filtered.copy;
    [self.tableView reloadData];
    [self updateHero];
}

- (UILabel *)workspaceLabel:(NSString *)text size:(CGFloat)size bold:(BOOL)bold color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [[UIFontMetrics defaultMetrics] scaledFontForFont:(bold ? PPFontMedium(size) : PPFontRegular(size))];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentNatural;
    label.textColor = color;
    return label;
}

- (UIStackView *)workspaceStack:(NSArray<UIView *> *)views axis:(UILayoutConstraintAxis)axis spacing:(CGFloat)spacing {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis;
    stack.spacing = spacing;
    return stack;
}

- (UIView *)workspaceCard:(UIStackView *)stack color:(UIColor *)color inset:(CGFloat)inset {
    UIView *card = [UIView new];
    card.backgroundColor = color;
    PPApplyContinuousCorners(card, 20);
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:inset],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-inset],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:inset],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-inset]
    ]];
    return card;
}

- (UIView *)workspaceMetric:(UILabel *)value title:(NSString *)title symbol:(NSString *)symbol color:(UIColor *)color {
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.tintColor = color;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [icon.heightAnchor constraintEqualToConstant:23].active = YES;
    [icon.widthAnchor constraintEqualToConstant:23].active = YES;
    UIStackView *body = [self workspaceStack:@[icon,value,[self workspaceLabel:title size:PPFontCaption1 bold:YES color:[UIColor ppTextSecondary]]] axis:UILayoutConstraintAxisVertical spacing:8];
    body.alignment = UIStackViewAlignmentLeading;
    return [self workspaceCard:body color:UIColor.secondarySystemGroupedBackgroundColor inset:12];
}

- (UIButton *)workspaceButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = PPFontMedium(PPFontCallout);
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.contentEdgeInsets = UIEdgeInsetsMake(12,12,12,12);
    button.backgroundColor = AppPrimaryClr;
    PPApplyContinuousCorners(button,16);
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildWorkspace {
    UIColor *ink = [UIColor colorWithRed:0.31 green:0.045 blue:0.15 alpha:1];
    UILabel *title = [self workspaceLabel:kLang(@"Agents_Sov_Title") size:PPFontTitle2 bold:YES color:UIColor.whiteColor];
    UILabel *subtitle = [self workspaceLabel:kLang(@"Agents_Subtitle") size:PPFontSubheadline bold:NO color:[UIColor.whiteColor colorWithAlphaComponent:0.9]];
    UIStackView *hero = [self workspaceStack:@[title,subtitle] axis:UILayoutConstraintAxisVertical spacing:10];
    if (self.canManage) [hero addArrangedSubview:[self workspaceButton:kLang(@"Agents_New") action:@selector(didTapAdd)]];
    self.heroCountLabel = [self workspaceLabel:@"—" size:PPFontTitle2 bold:YES color:AppPrimaryClr];
    self.activeCount = [self workspaceLabel:@"—" size:PPFontTitle2 bold:YES color:[UIColor ppSuccess]];
    self.branchCount = [self workspaceLabel:@"—" size:PPFontTitle2 bold:YES color:[UIColor ppTextPrimary]];
    UIStackView *metrics = [self workspaceStack:@[
        [self workspaceMetric:self.heroCountLabel title:kLang(@"Agents_Sov_Total") symbol:@"person.2" color:AppPrimaryClr],
        [self workspaceMetric:self.activeCount title:kLang(@"Agents_Active") symbol:@"checkmark.circle" color:[UIColor ppSuccess]],
        [self workspaceMetric:self.branchCount title:kLang(@"Agents_Sov_Branches") symbol:@"building.2" color:[UIColor ppTextSecondary]]
    ] axis:UILayoutConstraintAxisHorizontal spacing:8];
    metrics.distribution = UIStackViewDistributionFillEqually;
    if (UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory)) metrics.axis = UILayoutConstraintAxisVertical;
    self.statusFilter = [[UISegmentedControl alloc] initWithItems:@[kLang(@"Agents_Sov_All"),kLang(@"Agents_Active"),kLang(@"Agents_Sov_Inactive")]];
    self.statusFilter.selectedSegmentIndex = 0;
    self.statusFilter.selectedSegmentTintColor = [AppPrimaryClr colorWithAlphaComponent:0.15];
    [self.statusFilter setTitleTextAttributes:@{NSFontAttributeName:PPFontMedium(PPFontCaption1)} forState:UIControlStateNormal];
    [self.statusFilter.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.statusFilter addTarget:self action:@selector(applyFilter) forControlEvents:UIControlEventValueChanged];
    self.stateLabel = [self workspaceLabel:@"" size:PPFontHeadline bold:YES color:[UIColor ppTextPrimary]];
    self.stateLabel.textAlignment = NSTextAlignmentCenter;
    self.stateAction = [self workspaceButton:kLang(@"Agents_New") action:@selector(didTapStateAction)];
    self.stateStack = [self workspaceStack:@[self.stateLabel,self.stateAction] axis:UILayoutConstraintAxisVertical spacing:14];
    UIView *state = [self workspaceCard:self.stateStack color:UIColor.secondarySystemGroupedBackgroundColor inset:24];
    self.searchController.searchBar.searchTextField.font = PPFontRegular(PPFontSubheadline);
    UIStackView *stack = [self workspaceStack:@[
        [self workspaceCard:hero color:ink inset:20], metrics,
        [self workspaceLabel:kLang(@"Agents_Sov_Directory") size:PPFontHeadline bold:YES color:[UIColor ppTextPrimary]],
        self.searchController.searchBar, self.statusFilter, state
    ] axis:UILayoutConstraintAxisVertical spacing:12];
    [self.searchController.searchBar.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    self.heroHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0,0,CGRectGetWidth(self.tableView.bounds),1)];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.heroHeaderView addSubview:stack];
    NSLayoutConstraint *width = [stack.widthAnchor constraintEqualToAnchor:self.heroHeaderView.widthAnchor constant:-32];
    width.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.heroHeaderView.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:760],width,
        [stack.topAnchor constraintEqualToAnchor:self.heroHeaderView.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:self.heroHeaderView.bottomAnchor constant:-12]
    ]];
    self.tableView.tableHeaderView = self.heroHeaderView;
    [self updateHero];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self resizeWorkspaceHeader];
}

- (void)resizeWorkspaceHeader {
    UIView *header = self.heroHeaderView;
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (!header || width <= 32) return;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width,0)
        withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat height = ceil(size.height);
    if (fabs(height-CGRectGetHeight(header.frame)) > 0.5 || fabs(width-CGRectGetWidth(header.frame)) > 0.5) {
        header.frame = CGRectMake(0,0,width,height);
        self.tableView.tableHeaderView = header;
    }
}

- (void)didTapStateAction {
    if (!self.hasAccess) return;
    if (self.loadFailed) {
        [self.listenerRegistration remove];
        self.listenerRegistration = nil;
        self.loadFailed = NO;
        [self updateHero];
        [self startListening];
    } else if (self.agents.count == 0 && self.canManage) {
        [self didTapAdd];
    } else {
        self.searchController.searchBar.text = @"";
        self.statusFilter.selectedSegmentIndex = 0;
        [self applyFilter];
    }
}

- (void)updateHero {
    NSInteger active = 0;
    NSMutableSet *branches = [NSMutableSet set];
    for (PPAgentModel *a in self.agents) {
        if (a.isActive) active++;
        if (a.branchId.length) [branches addObject:a.branchId];
    }
    self.heroCountLabel.text = self.hasLoadedAgents ? [NSString stringWithFormat:@"%lu",(unsigned long)self.agents.count] : @"—";
    self.activeCount.text = self.hasLoadedAgents ? [NSString stringWithFormat:@"%ld",(long)active] : @"—";
    self.branchCount.text = self.hasLoadedAgents ? [NSString stringWithFormat:@"%lu",(unsigned long)branches.count] : @"—";
    self.stateStack.superview.hidden = self.hasLoadedAgents && !self.loadFailed && self.filteredAgents.count > 0;
    self.stateAction.hidden = YES;
    if (!self.hasAccess) self.stateLabel.text = kLang(@"Agents_Sov_NoAccess");
    else if (self.loadFailed) {
        self.stateLabel.text = kLang(@"Error_Generic");
        [self.stateAction setTitle:kLang(@"Agents_Sov_Retry") forState:UIControlStateNormal];
        self.stateAction.hidden = NO;
    } else if (!self.hasLoadedAgents) self.stateLabel.text = kLang(@"Agents_Sov_Loading");
    else if (self.agents.count == 0) {
        self.stateLabel.text = kLang(@"Agents_Sov_Empty");
        [self.stateAction setTitle:kLang(@"Agents_New") forState:UIControlStateNormal];
        self.stateAction.hidden = !self.canManage;
    } else {
        self.stateLabel.text = kLang(@"Agents_Sov_NoResults");
        [self.stateAction setTitle:kLang(@"Agents_Sov_Reset") forState:UIControlStateNormal];
        self.stateAction.hidden = NO;
    }
    [self resizeWorkspaceHeader];
}

#pragma mark - TableView DataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredAgents.count;
}

- (UIColor *)colorForRole:(PPAgentRole)role {
    switch (role) {
        case PPAgentRoleManager: return [UIColor ppPrimary];
        case PPAgentRoleCashier: return [UIColor ppWarning];
        case PPAgentRoleViewer:  return [UIColor ppTextTertiary];
        case PPAgentRoleSales:
        default:                 return AppPrimaryClr;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kAgentCellID forIndexPath:indexPath];
    PPAgentModel *agent = self.filteredAgents[indexPath.row];
    UIColor *roleColor = [self colorForRole:agent.role];
    
    UIImageView *iconView = [cell.contentView viewWithTag:100];
    if (!iconView) {
        iconView = [[UIImageView alloc] init];
        iconView.tag = 100;
        iconView.translatesAutoresizingMaskIntoConstraints = NO;
        iconView.layer.cornerRadius = PPSpaceXL;
        iconView.clipsToBounds = YES;
        iconView.contentMode = UIViewContentModeCenter;
        iconView.tintColor = [UIColor whiteColor];
        [cell.contentView addSubview:iconView];
        
        [NSLayoutConstraint activateConstraints:@[
            [iconView.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:PPSpaceMD],
            [iconView.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [iconView.widthAnchor constraintEqualToConstant:PPSpace4XL],
            [iconView.heightAnchor constraintEqualToConstant:PPSpace4XL],
        ]];
    }
    iconView.backgroundColor = [roleColor colorWithAlphaComponent:0.12];
    iconView.tintColor = roleColor;
    iconView.image = [[UIImage systemImageNamed:@"person.text.rectangle"]
                      imageWithConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:PPSpaceLG weight:UIImageSymbolWeightMedium]];
    
    UILabel *nameLabel = [cell.contentView viewWithTag:101];
    if (!nameLabel) {
        nameLabel = [[UILabel alloc] init];
        nameLabel.tag = 101;
        nameLabel.font = PPFontMedium(PPFontHeadline);
        nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:nameLabel];
        
        [NSLayoutConstraint activateConstraints:@[
            [nameLabel.leadingAnchor constraintEqualToAnchor:iconView.trailingAnchor constant:PPSpaceMD],
            [nameLabel.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:PPSpaceMD + 2],
            [nameLabel.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-110],
        ]];
    }
    nameLabel.text = [agent localizedName];
    nameLabel.textColor = agent.isActive ? [UIColor ppTextPrimary] : [UIColor ppTextTertiary];
    
    UILabel *detailLabel = [cell.contentView viewWithTag:102];
    if (!detailLabel) {
        detailLabel = [[UILabel alloc] init];
        detailLabel.tag = 102;
        detailLabel.font = PPFontRegular(PPFontSubheadline);
        detailLabel.textColor = [UIColor ppTextSecondary];
        detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:detailLabel];
        
        [NSLayoutConstraint activateConstraints:@[
            [detailLabel.leadingAnchor constraintEqualToAnchor:nameLabel.leadingAnchor],
            [detailLabel.topAnchor constraintEqualToAnchor:nameLabel.bottomAnchor constant:PPSpaceXXS],
            [detailLabel.trailingAnchor constraintEqualToAnchor:nameLabel.trailingAnchor],
        ]];
    }
    detailLabel.text = [NSString stringWithFormat:@"%@ · %@", agent.uid, [agent localizedBranchName]];
    
    UILabel *metaLabel = [cell.contentView viewWithTag:103];
    if (!metaLabel) {
        metaLabel = [[UILabel alloc] init];
        metaLabel.tag = 103;
        metaLabel.font = PPFontRegular(PPFontCaption1);
        metaLabel.textColor = [UIColor ppTextTertiary];
        metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:metaLabel];
        
        [NSLayoutConstraint activateConstraints:@[
            [metaLabel.leadingAnchor constraintEqualToAnchor:nameLabel.leadingAnchor],
            [metaLabel.topAnchor constraintEqualToAnchor:detailLabel.bottomAnchor constant:PPSpaceXXS],
            [metaLabel.trailingAnchor constraintEqualToAnchor:nameLabel.trailingAnchor],
            [metaLabel.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-PPSpaceMD - 2],
        ]];
    }
    metaLabel.text = [NSString stringWithFormat:@"%@: %@ · %@: %@%.0f%%",
                      kLang(@"Agents_Role"), [agent localizedRoleName],
                      kLang(@"Agents_Commission"),
                      @"",
                      agent.commissionRate];
    
    UILabel *roleBadge = [cell.contentView viewWithTag:104];
    if (!roleBadge) {
        roleBadge = [[UILabel alloc] init];
        roleBadge.tag = 104;
        roleBadge.font = PPFontMedium(PPFontCaption2);
        roleBadge.textColor = [UIColor whiteColor];
        roleBadge.backgroundColor = roleColor;
        roleBadge.textAlignment = NSTextAlignmentCenter;
        roleBadge.layer.cornerRadius = PPSpaceXS;
        roleBadge.clipsToBounds = YES;
        roleBadge.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:roleBadge];
        
        [NSLayoutConstraint activateConstraints:@[
            [roleBadge.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-PPSpaceMD],
            [roleBadge.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [roleBadge.widthAnchor constraintGreaterThanOrEqualToConstant:PPSpace4XL + PPSpaceXS],
            [roleBadge.heightAnchor constraintEqualToConstant:PPSpaceLG + 4],
        ]];
    }
    roleBadge.text = kLang(agent.isActive ? @"Agents_Active" : @"Agents_Sov_Inactive");
    roleBadge.backgroundColor = agent.isActive ? [UIColor ppSuccess] : [UIColor ppTextSecondary];
    nameLabel.numberOfLines = 0;
    detailLabel.numberOfLines = 0;
    metaLabel.numberOfLines = 0;
    cell.accessoryType = self.canManage ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    
    UIView *selBg = [UIView new];
    selBg.backgroundColor = [AppPrimaryClr colorWithAlphaComponent:0.08];
    cell.selectedBackgroundView = selBg;
    
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.canManage;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    PPAgentModel *agent = self.filteredAgents[indexPath.row];
    if (!self.canManage) return nil;
    
    UIContextualAction *toggleAction = [UIContextualAction contextualActionWithStyle:agent.isActive ? UIContextualActionStyleDestructive : UIContextualActionStyleNormal
                                                                              title:agent.isActive ? kLang(@"Agents_Deactivate") : kLang(@"Agents_Activate")
                                                                            handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        [self toggleActive:agent];
        completionHandler(YES);
    }];
    toggleAction.backgroundColor = agent.isActive ? [UIColor ppError] : [UIColor ppSuccess];
    return [UISwipeActionsConfiguration configurationWithActions:@[toggleAction]];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.canManage) return;
    PPAgentModel *agent = self.filteredAgents[indexPath.row];
    PPAgentEditorViewController *editor = [[PPAgentEditorViewController alloc] initWithAgent:agent];
    [self.navigationController pushViewController:editor animated:YES];
}

#pragma mark - Actions

- (void)didTapAdd {
    if (!self.canManage) return;
    PPAgentEditorViewController *editor = [[PPAgentEditorViewController alloc] initWithAgent:nil];
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)toggleActive:(PPAgentModel *)agent {
    if (!self.canManage) return;
    BOOL newActive = !agent.isActive;
    [[[[FIRFirestore firestore] collectionWithPath:kPPAgentsCol] documentWithPath:agent.agentID]
     updateData:@{
        @"isActive": @(newActive),
        @"updatedAt": [FIRFieldValue fieldValueForServerTimestamp],
    } completion:^(NSError *error) {
        if (error) {
            [PPHUD showError:kLang(@"Error_Generic")];
        } else {
            [PPHUD showSuccess:newActive ? kLang(@"Agents_Activated") : kLang(@"Agents_Deactivated")];
            [self writeToggleAuditLog:agent newActive:newActive];
        }
    }];
}

- (void)writeToggleAuditLog:(PPAgentModel *)agent newActive:(BOOL)newActive {
    NSString *uid = [FIRAuth auth].currentUser.uid ?: @"";
    [[[[FIRFirestore firestore] collectionWithPath:@"AdminAuditLogs"] documentWithAutoID]
     setData:@{
        @"action": @"toggle_agent_active",
        @"targetCollection": kPPAgentsCol,
        @"targetId": agent.agentID ?: @"",
        @"adminUid": uid,
        @"before": @{@"isActive": @(!newActive)},
        @"after": @{@"isActive": @(newActive)},
        @"timestamp": [FIRFieldValue fieldValueForServerTimestamp],
    }];
}

#pragma mark - UISearchResultsUpdating

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilter];
}

#pragma mark - Entrance Animation

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self runEntranceIfNeeded];
}

- (void)runEntranceIfNeeded {
    if (self.didPrepareEntrance || UIAccessibilityIsReduceMotionEnabled()) return;
    self.didPrepareEntrance = YES;
    
    self.heroHeaderView.alpha = 0;
    self.heroHeaderView.transform = CGAffineTransformMakeTranslation(0, 14);
    
    [UIView animateWithDuration:0.42 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.heroHeaderView.alpha = 1;
        self.heroHeaderView.transform = CGAffineTransformIdentity;
    } completion:nil];
    
    [self.tableView.visibleCells enumerateObjectsUsingBlock:^(UITableViewCell *cell, NSUInteger idx, BOOL *stop) {
        cell.alpha = 0;
        cell.transform = CGAffineTransformMakeTranslation(0, 10);
        [UIView animateWithDuration:0.32 delay:0.08 + idx * 0.04 options:UIViewAnimationOptionCurveEaseOut animations:^{
            cell.alpha = 1;
            cell.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
}

- (void)dealloc {
    [self.listenerRegistration remove];
}

@end
