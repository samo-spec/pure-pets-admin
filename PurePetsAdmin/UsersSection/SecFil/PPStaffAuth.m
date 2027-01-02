//
//  PPStaffAuth.m
//  PurePetsAdmin
//
//  Staff authorization sourced from canonical `staff_users/{uid}`.
//

#import "PPStaffAuth.h"
#import "PPStaffAuthCatalog.generated.m"
#import <CoreFoundation/CoreFoundation.h>
@import Firebase;
@import FirebaseAuth;
@import FirebaseAppCheck;

#pragma mark - Staff Status Constants

PPStaffStatus const PPStaffStatusActive   = @"active";
PPStaffStatus const PPStaffStatusDisabled = @"disabled";

static NSString * const kPPStaffAuthUsersCollection = @"staff_users";
static NSString * const kPPStaffAuthAccountTypeStaff = @"staff";


static NSString *PPStaffSafeString(id value) {
    if ([value isKindOfClass:NSString.class]) {
        return [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    if ([value isKindOfClass:NSNumber.class]) {
        return [[(NSNumber *)value stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    return @"";
}

static NSDictionary *PPStaffSafeDictionary(id value) {
    return [value isKindOfClass:NSDictionary.class] ? (NSDictionary *)value : @{};
}

static BOOL PPStaffStrictBooleanTrue(id value) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    CFTypeRef type = (__bridge CFTypeRef)value;
    return CFGetTypeID(type) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)type);
}

static NSArray<NSString *> *PPStaffCanonicalPermissionKeys(id value) {
    NSMutableOrderedSet<NSString *> *ordered = [NSMutableOrderedSet orderedSet];
    NSSet<NSString *> *knownPermissions = [NSSet setWithArray:PPStaffAllPermissionKeys()];

    if (![value isKindOfClass:NSArray.class]) {
        return @[];
    }

    for (id entry in (NSArray *)value) {
        NSString *normalized = PPStaffSafeString(entry);
        if (normalized.length > 0 && [knownPermissions containsObject:normalized]) {
            [ordered addObject:normalized];
        }
    }

    return ordered.array ?: @[];
}

#pragma mark - PPStaffDoc

@interface PPStaffDoc ()
@property (nonatomic, assign) BOOL campaignRestricted;
@end

@implementation PPStaffDoc

- (instancetype)initWithDictionary:(NSDictionary *)dict uid:(NSString *)uid {
    if ((self = [super init])) {
        NSDictionary *root = PPStaffSafeDictionary(dict);

        NSString *resolvedRoleValue = PPStaffSafeString(root[@"role"]);
        if (resolvedRoleValue.length == 0) resolvedRoleValue = PPStaffSafeString(root[@"staffRole"]);
        if (resolvedRoleValue.length == 0) resolvedRoleValue = PPStaffSafeString(root[@"roleName"]);

        // Firestore Rules only admit the exact literal `active`; do not make
        // status case-insensitive here or grant client-only access.
        NSString *statusValue = PPStaffSafeString(root[@"status"]);

        _uid = PPStaffSafeString(uid);
        // Collection membership is the staff authority. Keep the normalized
        // value for legacy consumers that still render UserModel.accountType.
        _accountType = kPPStaffAuthAccountTypeStaff;
        _roleIdentifier = resolvedRoleValue;
        NSString *storedRoleName = PPStaffSafeString(root[@"roleName"]);
        _roleName = storedRoleName.length > 0 ? storedRoleName : nil;
        PPStaffRole normalizedRole = PPStaffNormalizedRole(resolvedRoleValue);
        _role = normalizedRole ?: PPStaffRoleViewer;
        _status = [statusValue isEqualToString:PPStaffStatusActive] ? PPStaffStatusActive : PPStaffStatusDisabled;
        // Canonical staff authority is the explicit server projection. Missing,
        // empty, or unknown permissions fail closed; role labels never create
        // client-only access.
        NSArray<NSString *> *explicitPermissions = PPStaffCanonicalPermissionKeys(root[@"permissions"]);
        _explicitPermissions = explicitPermissions;
        _permissions = explicitPermissions.count > 0
            ? explicitPermissions
            : (normalizedRole ? [PPStaffAuth defaultPermissionsForStaffRole:normalizedRole] : @[]);
        // Preserve absence separately from an unknown/malformed mode. Query
        // planning must not normalize invalid modes into legacy compatibility.
        id authorizationMode = root[@"authorizationMode"];
        _authorizationMode = authorizationMode == nil ? nil :
            ([authorizationMode isKindOfClass:NSString.class] ? [authorizationMode copy] : @"");
        NSDictionary *authorization = PPStaffSafeDictionary(root[@"authorization"]);
        _authorizationGlobalPermissions = PPStaffCanonicalPermissionKeys(authorization[@"globalPermissions"]);
        _scope = PPStaffSafeDictionary(root[@"scope"]);
        _campaignRestricted = root[@"uid"] && ![root[@"uid"] isEqual:uid];
        for (NSString *key in @[@"isBlocked", @"blocked", @"banned", @"deactivated", @"isDeleted", @"deleted",
                                @"isDisabled", @"disabled", @"isSuspended", @"suspended"]) {
            if (PPStaffStrictBooleanTrue(root[key])) _campaignRestricted = YES;
        }
        for (NSString *key in @[@"accountStatus", @"staffStatus"]) {
            NSString *value = [PPStaffSafeString(root[key]) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([@[@"blocked", @"banned", @"disabled", @"deactivated", @"deleted", @"inactive", @"rejected", @"suspended"]
                 containsObject:value.lowercaseString]) _campaignRestricted = YES;
        }
        NSNumber *revision = [root[@"revision"] isKindOfClass:NSNumber.class] ? root[@"revision"] : @0;
        _revision = MAX(0, revision.integerValue);
        NSString *displayName = PPStaffSafeString(root[@"displayName"]);
        if (displayName.length == 0) displayName = PPStaffSafeString(root[@"name"]);
        if (displayName.length == 0) displayName = PPStaffSafeString(root[@"UserName"]);
        _displayName = displayName.length > 0 ? displayName : nil;
        NSString *email = PPStaffSafeString(root[@"email"]);
        if (email.length == 0) email = PPStaffSafeString(root[@"UserEmail"]);
        _email = email.length > 0 ? email : nil;
        NSString *phone = PPStaffSafeString(root[@"phone"]);
        if (phone.length == 0) phone = PPStaffSafeString(root[@"phoneNumber"]);
        if (phone.length == 0) phone = PPStaffSafeString(root[@"MobileNo"]);
        _phone = phone.length > 0 ? phone : nil;
        NSString *photoURL = PPStaffSafeString(root[@"photoURL"]);
        if (photoURL.length == 0) photoURL = PPStaffSafeString(root[@"photoUrl"]);
        if (photoURL.length == 0) photoURL = PPStaffSafeString(root[@"UserImageUrl"]);
        _photoURL = photoURL.length > 0 ? photoURL : nil;
        _verified = PPStaffStrictBooleanTrue(root[@"emailVerified"] ?: root[@"verified"]);

        NSNumber *claimsVersion = [root[@"claimsVersion"] isKindOfClass:NSNumber.class] ? root[@"claimsVersion"] : nil;
        _claimsVersion = claimsVersion.integerValue;

        NSString *updatedBy = PPStaffSafeString(root[@"updatedBy"]);
        _updatedBy = updatedBy.length > 0 ? updatedBy : nil;
    }
    return self;
}

- (BOOL)isActive {
    return [self.status isEqualToString:PPStaffStatusActive];
}

- (BOOL)isAdmin {
    return [PPStaffAuth isAdminRole:self.role] && self.isActive;
}

- (BOOL)canAccessStaffWorkspace {
    if (!self.isActive) return NO;
    if ([self.role isEqualToString:PPStaffRoleDeliveryDriver]) return YES;
    if ([self.roleIdentifier isEqualToString:@"driver"] || [self.roleIdentifier isEqualToString:@"delivery_driver"]) return YES;
    return [self hasPermission:kStaffPermDashboardView] || self.permissions.count > 0;
}

- (BOOL)hasGlobalCampaignPermission:(NSString *)permission {
    if (!self.isActive || self.campaignRestricted || !permission.length ||
        ![@[kStaffPermCampaignsView, kStaffPermCampaignsEdit, kStaffPermCampaignsPublish, kStaffPermCampaignsSettings]
          containsObject:permission]) return NO;
    if ([self.authorizationMode isEqualToString:@"enforced"]) {
        return [self.authorizationGlobalPermissions containsObject:permission];
    }
    if (self.authorizationMode && ![@[@"legacy", @"shadow", @"prepared"] containsObject:self.authorizationMode]) return NO;
    return self.hasGlobalScope && [self.explicitPermissions containsObject:permission];
}

- (BOOL)canManageBannerGroups {
    // Existing groups keep their separate legacy permission.
    return !self.campaignRestricted && [self hasPermission:kStaffPermBannersManage] &&
        ([self.authorizationMode isEqualToString:@"enforced"]
            ? [self.authorizationGlobalPermissions containsObject:kStaffPermBannersManage] : self.hasGlobalScope);
}

- (BOOL)canOpenBannerWorkspace {
    return [self hasGlobalCampaignPermission:kStaffPermCampaignsView] || self.canManageBannerGroups;
}

- (BOOL)hasGlobalScope {
    return PPStaffStrictBooleanTrue(self.scope[@"global"]);
}

BOOL PPStaffMatchesPermission(NSArray<NSString *> *granted, NSString *perm) {
    if (!perm.length || !granted.count) return NO;
    if ([granted containsObject:perm]) return YES;
    if ([perm isEqualToString:@"pos.credit.issue"] && [granted containsObject:@"pos.credit_terms.issue"]) return YES;
    if ([perm isEqualToString:@"pos.credit_terms.issue"] && [granted containsObject:@"pos.credit.issue"]) return YES;
    if ([perm isEqualToString:@"pos.credit.approve"] && [granted containsObject:@"pos.credit_terms.approve"]) return YES;
    if ([perm isEqualToString:@"pos.credit_terms.approve"] && [granted containsObject:@"pos.credit.approve"]) return YES;
    return NO;
}

- (BOOL)hasPermission:(NSString *)perm {
    if (!perm.length || !self.isActive) return NO;
    return PPStaffMatchesPermission(self.permissions, perm);
}

- (BOOL)hasAnyPermission:(NSArray<NSString *> *)perms {
    if (!self.isActive) return NO;
    for (NSString *permission in perms) {
        if ([self hasPermission:permission]) {
            return YES;
        }
    }
    return NO;
}

- (NSArray<NSString *> *)assignedBranchIDs {
    NSArray *branches = self.scope[@"branchIds"];
    if ([branches isKindOfClass:NSArray.class]) {
        return branches;
    }
    return @[];
}

- (NSString *)defaultBranchID {
    NSString *def = PPStaffSafeString(self.scope[@"defaultBranchId"]);
    if (def.length > 0) return def;
    return self.assignedBranchIDs.firstObject;
}

- (NSDictionary<NSString *, NSArray<NSString *> *> *)branchPermissions {
    NSDictionary *perms = self.scope[@"branchPermissions"];
    if ([perms isKindOfClass:NSDictionary.class]) {
        return perms;
    }
    return nil;
}

- (BOOL)hasAccessToBranch:(NSString *)branchID {
    if (!branchID.length || !self.isActive) return NO;
    if (self.hasGlobalScope) return YES;
    return [self.assignedBranchIDs containsObject:branchID];
}

- (BOOL)hasPermission:(NSString *)perm inBranch:(NSString * _Nullable)branchID {
    if (!perm.length || !self.isActive) return NO;
    if (branchID.length && ![self hasAccessToBranch:branchID]) return NO;
    if (branchID.length && self.branchPermissions[branchID]) {
        NSArray<NSString *> *branchPerms = self.branchPermissions[branchID];
        if ([branchPerms isKindOfClass:NSArray.class]) {
            if (PPStaffMatchesPermission(branchPerms, perm)) return YES;
        }
    }
    return [self hasPermission:perm];
}

- (NSString *)localizedRoleName {
    if (self.roleName.length > 0) {
        return self.roleName;
    }
    if ([self.roleIdentifier hasPrefix:@"custom_"] || [self.role hasPrefix:@"custom_"]) {
        return NSLocalizedString(@"StaffRole_CUSTOM", @"دور مخصص");
    }
    return [PPStaffAuth localizedRoleName:self.role];
}

@end

#pragma mark - PPStaffAuth

@interface PPStaffAuth ()
@property (nonatomic, strong) FIRFirestore *db;
@property (nonatomic, strong, nullable) PPStaffDoc *cachedCurrentStaff;
@end

@implementation PPStaffAuth

+ (instancetype)shared {
    static PPStaffAuth *sharedInstance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [PPStaffAuth new];
    });
    return sharedInstance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _db = [FIRFirestore firestore];
    }
    return self;
}

- (FIRDocumentReference *)staffDoc:(NSString *)uid {
    return [[self.db collectionWithPath:kPPStaffAuthUsersCollection] documentWithPath:uid];
}

- (PPStaffDoc * _Nullable)pp_staffDocFromSnapshot:(FIRDocumentSnapshot * _Nullable)snapshot {
    if (!snapshot.exists) {
        return nil;
    }

    return [[PPStaffDoc alloc] initWithDictionary:snapshot.data ?: @{} uid:snapshot.documentID ?: @""];
}

- (void)fetchStaffDoc:(NSString *)uid completion:(PPStaffDocCompletion)completion {
    if (!uid.length) {
        NSLog(@"🛡️  [PPADMIN BACKEND] fetchStaffDoc aborted: missing UID");
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"PPStaffAuth"
                                                code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"Missing uid"}]);
        }
        return;
    }

    NSLog(@"🛡️  [PPADMIN BACKEND] Querying Firestore staff document: staff_users/%@", uid);
    [[self staffDoc:uid] getDocumentWithCompletion:^(FIRDocumentSnapshot * _Nullable snapshot, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                NSLog(@"❌ [PPADMIN BACKEND] Failed fetching staff_users/%@: %@", uid, error.localizedDescription);
                if (completion) completion(nil, error);
                return;
            }
            if (!snapshot.exists) {
                NSLog(@"⚠️  [PPADMIN BACKEND] Document not found in staff_users/%@", uid);
                if (completion) completion(nil, nil);
                return;
            }
            PPStaffDoc *doc = [self pp_staffDocFromSnapshot:snapshot];
            if (doc && [[FIRAuth auth].currentUser.uid isEqualToString:uid]) {
                self.cachedCurrentStaff = doc.canAccessStaffWorkspace ? doc : nil;
            }
            NSLog(@"✅ [PPADMIN BACKEND] Successfully resolved staff_users/%@ | role=%@ | status=%@ | perms=%lu | active=%d",
                  uid, doc.role, doc.status, (unsigned long)doc.permissions.count, doc.isActive);
            if (completion) completion(doc, nil);
        });
    }];
}

- (id<FIRListenerRegistration>)listenStaffDoc:(NSString *)uid onChange:(PPStaffDocCompletion)block {
    if (!uid.length) {
        NSLog(@"🛡️  [PPADMIN BACKEND] listenStaffDoc aborted: missing UID");
        if (block) {
            block(nil, [NSError errorWithDomain:@"PPStaffAuth"
                                           code:2
                                       userInfo:@{NSLocalizedDescriptionKey: @"Missing uid"}]);
        }
        return nil;
    }

    NSLog(@"🛡️  [PPADMIN BACKEND] Subscribing to snapshot listener for staff_users/%@", uid);
    return [[self staffDoc:uid] addSnapshotListener:^(FIRDocumentSnapshot * _Nullable snapshot, NSError * _Nullable error) {
        if (error) {
            NSLog(@"❌ [PPADMIN BACKEND] Snapshot listener error on staff_users/%@: %@", uid, error.localizedDescription);
            if (block) block(nil, error);
            return;
        }
        PPStaffDoc *doc = [self pp_staffDocFromSnapshot:snapshot];
        if (doc) {
            NSLog(@"🔄 [PPADMIN BACKEND] Snapshot update for staff_users/%@ | role=%@ | status=%@ | perms=%lu",
                  uid, doc.role, doc.status, (unsigned long)doc.permissions.count);
        } else {
            NSLog(@"⚠️  [PPADMIN BACKEND] Snapshot update: staff_users/%@ does not exist", uid);
        }
        if ([[FIRAuth auth].currentUser.uid isEqualToString:uid]) {
            self.cachedCurrentStaff = doc.canAccessStaffWorkspace ? doc : nil;
        }
        if (block) block(doc, nil);
    }];
}

- (void)fetchAllStaff:(PPStaffListCompletion)completion {
    FIRQuery *query = [[self.db collectionWithPath:kPPStaffAuthUsersCollection]
        queryWhereField:@"status" isEqualTo:PPStaffStatusActive];

    [query getDocumentsWithCompletion:^(FIRQuerySnapshot * _Nullable snapshot, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                if (completion) completion(nil, error);
                return;
            }

            NSMutableArray<PPStaffDoc *> *docs = [NSMutableArray array];
            for (FIRDocumentSnapshot *document in snapshot.documents) {
                PPStaffDoc *doc = [self pp_staffDocFromSnapshot:document];
                if (doc && doc.isActive) {
                    [docs addObject:doc];
                }
            }
            if (completion) completion(docs.copy, nil);
        });
    }];
}

- (id<FIRListenerRegistration>)listenAllStaff:(PPStaffListCompletion)block {
    FIRQuery *query = [self.db collectionWithPath:kPPStaffAuthUsersCollection];

    return [query addSnapshotListener:^(FIRQuerySnapshot * _Nullable snapshot, NSError * _Nullable error) {
        if (error) {
            if (block) block(nil, error);
            return;
        }

        NSMutableArray<PPStaffDoc *> *docs = [NSMutableArray array];
        for (FIRDocumentSnapshot *document in snapshot.documents) {
            PPStaffDoc *doc = [self pp_staffDocFromSnapshot:document];
            if (doc) {
                [docs addObject:doc];
            }
        }
        if (block) block(docs.copy, nil);
    }];
}

- (void)checkCurrentUserIsStaff:(void(^)(BOOL isStaff, PPStaffDoc * _Nullable doc))completion {
    NSString *uid = [FIRAuth auth].currentUser.uid;
    if (!uid.length) {
        self.cachedCurrentStaff = nil;
        if (completion) completion(NO, nil);
        return;
    }

    [self fetchStaffDoc:uid completion:^(PPStaffDoc * _Nullable doc, NSError * _Nullable error) {
        (void)error;
        BOOL isStaff = doc.canAccessStaffWorkspace;
        self.cachedCurrentStaff = isStaff ? doc : nil;
        if (completion) completion(isStaff, doc);
    }];
}

- (void)pp_verifySessionAppCheckForUID:(NSString *)uid
                          forceRefresh:(BOOL)forceRefresh
                            completion:(void (^)(NSError * _Nullable))completion {
    [[FIRAppCheck appCheck] tokenForcingRefresh:forceRefresh completion:^(FIRAppCheckToken *token, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![[FIRAuth auth].currentUser.uid isEqualToString:uid]) {
                completion([NSError errorWithDomain:@"PPStaffSessionVerificationError" code:2 userInfo:@{
                    NSLocalizedDescriptionKey: @"Staff session changed."
                }]);
                return;
            }
            NSArray<NSString *> *parts = [token.token componentsSeparatedByString:@"."];
            BOOL usable = !error && parts.count == 3 && parts[0].length && parts[1].length && parts[2].length;
            if (usable) {
                completion(nil);
            } else if (!forceRefresh) {
                [self pp_verifySessionAppCheckForUID:uid forceRefresh:YES completion:completion];
            } else {
                NSLog(@"[PPStaffAuth] App Check verification failed (%@/%ld)", error.domain ?: @"invalid-token", (long)error.code);
                completion([NSError errorWithDomain:@"PPStaffSessionVerificationError" code:1 userInfo:@{
                    NSLocalizedDescriptionKey: kLang(@"StatusAppCheckInvalid")
                }]);
            }
        });
    }];
}

- (void)refreshCurrentStaff:(PPStaffDocCompletion)completion {
    FIRUser *user = [FIRAuth auth].currentUser;
    NSString *uid = user.uid;
    if (!uid.length) {
        self.cachedCurrentStaff = nil;
        if (completion) completion(nil, nil);
        return;
    }
    self.cachedCurrentStaff = nil;
    [self pp_verifySessionAppCheckForUID:uid forceRefresh:NO completion:^(NSError *verificationError) {
        if (verificationError) {
            if (completion) completion(nil, verificationError);
            return;
        }
        [user getIDTokenForcingRefresh:YES completion:^(NSString *token, NSError *tokenError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (![[FIRAuth auth].currentUser.uid isEqualToString:uid]) {
                    if (completion) completion(nil, [NSError errorWithDomain:@"PPStaffSessionVerificationError" code:2 userInfo:nil]);
                    return;
                }
                if (tokenError || !token.length) {
                    NSLog(@"[PPStaffAuth] Auth token refresh failed (%@/%ld)", tokenError.domain ?: @"empty-token", (long)tokenError.code);
                    if (completion) completion(nil, tokenError ?: [NSError errorWithDomain:@"PPStaffSessionVerificationError" code:3 userInfo:nil]);
                    return;
                }
                // Restoration requires current server authorization, never a cached staff document.
                [[self staffDoc:uid] getDocumentWithSource:FIRFirestoreSourceServer completion:^(FIRDocumentSnapshot *snapshot, NSError *readError) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (![[FIRAuth auth].currentUser.uid isEqualToString:uid]) {
                            if (completion) completion(nil, [NSError errorWithDomain:@"PPStaffSessionVerificationError" code:2 userInfo:nil]);
                            return;
                        }
                        if (readError) {
                            NSLog(@"[PPStaffAuth] Server authorization lookup failed (%@/%ld)", readError.domain, (long)readError.code);
                            if (completion) completion(nil, readError);
                            return;
                        }
                        PPStaffDoc *doc = [self pp_staffDocFromSnapshot:snapshot];
                        self.cachedCurrentStaff = doc.canAccessStaffWorkspace ? doc : nil;
                        if (completion) completion(doc, nil);
                    });
                }];
            });
        }];
    }];
}

#pragma mark - Legacy Role Mapping

+ (nonnull PPStaffRole)staffRoleFromLegacyRole:(NSInteger)legacyRole {
    switch (legacyRole) {
        case 8: return PPStaffRoleSuperAdmin;
        case 5: return PPStaffRolePaymentsManager;
        case 2: return PPStaffRoleOwner;
        case 6:
        case 7: return PPStaffRoleInventoryManager;
        case 4: return PPStaffRoleOperationsManager;
        case 3: return PPStaffRoleSupportAgent;
        case 1:
        default: return PPStaffRoleViewer;
    }
}

+ (NSInteger)legacyRoleFromStaffRole:(PPStaffRole)staffRole {
    PPStaffRole normalizedRole = PPStaffNormalizedRole(staffRole);
    if ([normalizedRole isEqualToString:PPStaffRoleSuperAdmin])        return 8;
    if ([normalizedRole isEqualToString:PPStaffRoleOwner])             return 2;
    if ([normalizedRole isEqualToString:PPStaffRoleOperationsManager]) return 4;
    if ([normalizedRole isEqualToString:PPStaffRoleInventoryManager])  return 6;
    if ([normalizedRole isEqualToString:PPStaffRolePaymentsManager])   return 5;
    if ([normalizedRole isEqualToString:PPStaffRoleSupportAgent])      return 3;
    if ([normalizedRole isEqualToString:PPStaffRoleDeliveryDriver])    return 16;
    if ([staffRole hasPrefix:@"custom_"])                              return 1;
    return 1;
}

+ (BOOL)isAdminRole:(PPStaffRole)role {
    return PPStaffIsAdminRole(role);
}

+ (NSArray<NSString *> *)defaultPermissionsForStaffRole:(PPStaffRole)role {
    return PPStaffDefaultPermissionsForRole(role);
}

+ (NSString *)localizedRoleName:(PPStaffRole)role {
    if ([role hasPrefix:@"custom_"]) {
        return NSLocalizedString(@"StaffRole_CUSTOM", @"دور مخصص");
    }
    return PPStaffLocalizedRoleName(role);
}


@end
