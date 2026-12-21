#import <Foundation/Foundation.h>

@protocol FIRListenerRegistration;

NS_ASSUME_NONNULL_BEGIN

@interface PPFulfillmentRecord : NSObject
@property (nonatomic, copy) NSString *fulfillmentID;
@property (nonatomic, copy) NSString *branchId;
@property (nonatomic, copy) NSString *regionId;
@property (nonatomic, copy) NSString *parentOrderID;
@property (nonatomic, copy) NSString *parentOrderNumber;
@property (nonatomic, copy) NSString *parentUserId;
@property (nonatomic, copy) NSString *customerID;
@property (nonatomic, copy) NSString *customerName;
@property (nonatomic, copy, nullable) NSString *customerPhone;
@property (nonatomic, copy, nullable) NSString *deliveryAddress;
@property (nonatomic, copy) NSString *ownerID;
@property (nonatomic, copy) NSString *ownerType;
@property (nonatomic, copy) NSString *fulfillmentMode;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *deliveryStatus;
@property (nonatomic, copy) NSString *deliveryCompanyID;
@property (nonatomic, copy) NSString *deliveryUserID;
/// Filtered by the evidence recorded on this snapshot. The server rechecks custody.
@property (nonatomic, copy, readonly) NSArray<NSString *> *recoveryTargets;
@property (nonatomic, copy) NSString *deliveryUserName;
@property (nonatomic, copy) NSString *deliveryUserPhone;
@property (nonatomic, copy) NSArray *items;
@property (nonatomic, copy) NSDictionary *money;
/// Historical delivery charge recorded on the parent order (never a per-child payout).
@property (nonatomic, strong, nullable) NSNumber *parentDeliveryFee;
@property (nonatomic, copy, nullable) NSDate *createdAt;
@property (nonatomic, copy, nullable) NSDate *updatedAt;
@property (nonatomic, copy, nullable) NSDate *adminOverrideAt;
@property (nonatomic, copy, nullable) NSString *adminOverrideBy;
@property (nonatomic, copy, nullable) NSString *adminOverrideReason;
@property (nonatomic, copy, nullable) NSString *adminOverrideCommandID;

- (instancetype)initWithDictionary:(NSDictionary *)dict documentID:(NSString *)docID;
@end

@interface PPFulfillmentService : NSObject
+ (instancetype)shared NS_SWIFT_NAME(shared());
+ (BOOL)isPartialReadError:(nullable NSError *)error;

- (void)fetchFulfillmentsWithCompletion:(void(^)(NSArray<PPFulfillmentRecord *> *records, NSError * _Nullable error))completion
    NS_SWIFT_NAME(fetchFulfillments(completion:));

- (id<FIRListenerRegistration>)observeFulfillmentsWithCompletion:(void(^)(NSArray<PPFulfillmentRecord *> *records, BOOL isFromCache, NSError * _Nullable error))completion
    NS_SWIFT_NAME(observeFulfillments(completion:));

- (id<FIRListenerRegistration>)observeFulfillmentsWithLimit:(NSInteger)limit
                                                completion:(void(^)(NSArray<PPFulfillmentRecord *> *records, BOOL isFromCache, NSError * _Nullable error))completion
    NS_SWIFT_NAME(observeFulfillments(limit:completion:));

/// Server-only, bounded diagnostic read of recent authorized parent orders.
/// Rows contain orderID, orderNumber, and reason (missing_children/invalid_link).
/// These are parent warnings, never synthetic fulfillment records. At most 20
/// parents and 20 declared children per parent are inspected. `limited` means
/// the scope/read budget could not establish exhaustive coverage.
- (void)fetchRecoveryOrdersWithCompletion:(void(^)(NSArray<NSDictionary *> *orders, BOOL limited, NSError * _Nullable error))completion
    NS_SWIFT_NAME(fetchRecoveryOrders(completion:));

- (id<FIRListenerRegistration>)observeFulfillment:(NSString *)fulfillmentID
                                       completion:(void(^)(PPFulfillmentRecord * _Nullable record, BOOL isFromCache, BOOL hasPendingWrites, NSError * _Nullable error))completion
    NS_SWIFT_NAME(observeFulfillment(_:completion:));

- (id<FIRListenerRegistration>)observeAdminOverrideCommand:(NSString *)fulfillmentID
                                      commandDocumentID:(NSString *)commandDocumentID
                                             completion:(void(^)(NSDictionary * _Nullable command, BOOL isFromCache, BOOL hasPendingWrites, NSError * _Nullable error))completion
    NS_SWIFT_NAME(observeAdminOverrideCommand(_:commandDocumentID:completion:));

- (void)fetchFulfillmentDetail:(NSString *)fulfillmentID completion:(void(^)(PPFulfillmentRecord * _Nullable record, NSArray *events, NSError * _Nullable error))completion
    NS_SWIFT_NAME(fetchFulfillmentDetail(_:completion:));

/// Reads the canonical fulfillment document from Firestore's server, never the
/// local cache. Use this only to reconcile a rejected optimistic command; it
/// intentionally does not make a client-side fulfillment mutation possible.
- (void)refreshFulfillmentFromServer:(NSString *)fulfillmentID
                          completion:(void(^)(PPFulfillmentRecord * _Nullable record, NSError * _Nullable error))completion
    NS_SWIFT_NAME(refreshFulfillmentFromServer(_:completion:));

/// Resolves the single official, platform-owned child using only the exact IDs
/// already bound to the parent order. Partner children are never returned.
- (void)fetchOfficialFulfillmentForParentOrderID:(NSString *)parentOrderID
                                  fulfillmentIDs:(NSArray<NSString *> *)fulfillmentIDs
                                      completion:(void(^)(PPFulfillmentRecord * _Nullable record, NSError * _Nullable error))completion
    NS_SWIFT_NAME(fetchOfficialFulfillment(parentOrderID:fulfillmentIDs:completion:));

- (id<FIRListenerRegistration>)observeFulfillmentEvents:(NSString *)fulfillmentID completion:(void(^)(NSArray<NSDictionary *> *events, NSError * _Nullable error))completion
    NS_SWIFT_NAME(observeFulfillmentEvents(_:completion:));

/// Metadata-aware timeline for distinguishing cached history from server evidence.
- (id<FIRListenerRegistration>)observeFulfillmentEventsWithMetadata:(NSString *)fulfillmentID
    completion:(void(^)(NSArray<NSDictionary *> *events, BOOL isFromCache, NSError * _Nullable error))completion
    NS_SWIFT_NAME(observeFulfillmentEventsWithMetadata(_:completion:));

- (void)resolveUserProfilesForIDs:(NSArray<NSString *> *)userIDs completion:(void(^)(NSDictionary<NSString *, NSString *> *names))completion
    NS_SWIFT_NAME(resolveUserProfiles(forIDs:completion:));

- (void)adminOverrideFulfillment:(NSString *)fulfillmentID
                   expectedStatus:(NSString *)expectedStatus
                    targetStatus:(NSString *)status
                          reason:(NSString *)reason
                             note:(nullable NSString *)note
                           notify:(BOOL)notify
                   pickupBranchID:(nullable NSString *)pickupBranchID
                        commandID:(NSString *)commandID
                        completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(adminOverride(_:expectedStatus:targetStatus:reason:note:notify:pickupBranchID:commandID:completion:));

- (void)adminOverrideFulfillment:(NSString *)fulfillmentID
                   expectedStatus:(NSString *)expectedStatus
                    targetStatus:(NSString *)status
                          reason:(NSString *)reason
                             note:(nullable NSString *)note
                           notify:(BOOL)notify
                        commandID:(NSString *)commandID
                        completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(adminOverride(_:expectedStatus:targetStatus:reason:note:notify:commandID:completion:));

/// Advances only the official platform child through the normal provider-side
/// lifecycle graph. The callable remains the authoritative permission and
/// transition gate and synchronizes the parent projection atomically.
- (void)fetchPickupOptionsForFulfillment:(PPFulfillmentRecord *)record
                             completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(fetchPickupOptions(for:completion:));

- (void)fetchPickupOptionsForFulfillment:(PPFulfillmentRecord *)record
                          afterBranchID:(nullable NSString *)afterBranchID
                             completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(fetchPickupOptions(for:afterBranchID:completion:));

- (void)transitionOfficialFulfillment:(PPFulfillmentRecord *)record
                       expectedStatus:(NSString *)expectedStatus
                                action:(NSString *)action
                                  note:(NSString *)note
                        pickupBranchID:(nullable NSString *)pickupBranchID
                             commandID:(NSString *)commandID
                            completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(transitionOfficialFulfillment(_:expectedStatus:action:note:pickupBranchID:commandID:completion:));

- (void)transitionOfficialFulfillment:(PPFulfillmentRecord *)record
                       expectedStatus:(NSString *)expectedStatus
                                action:(NSString *)action
                                  note:(NSString *)note
                        pickupBranchID:(nullable NSString *)pickupBranchID
                             itemReview:(nullable NSArray<NSDictionary<NSString *, id> *> *)itemReview
                             commandID:(NSString *)commandID
                            completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(transitionOfficialFulfillment(_:expectedStatus:action:note:pickupBranchID:itemReview:commandID:completion:));

- (void)transitionOfficialFulfillment:(PPFulfillmentRecord *)record
                       expectedStatus:(NSString *)expectedStatus
                                action:(NSString *)action
                                  note:(NSString *)note
                             commandID:(NSString *)commandID
                            completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(transitionOfficialFulfillment(_:expectedStatus:action:note:commandID:completion:));

/// Repairs only the recoverable fulfillment-v1 gap where the deterministic
/// official child is absent, then applies a legal `new_request` transition.
/// The callable performs the authority, scope, parent-state, idempotency, and
/// audit checks atomically; this client never writes fulfillment data directly.
- (void)initializeAndTransitionOfficialFulfillmentForOrderID:(NSString *)orderID
                                          expectedParentStatus:(NSString *)expectedParentStatus
                                                        action:(NSString *)action
                                                          note:(NSString *)note
                                                     commandID:(NSString *)commandID
                                                    completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(initializeAndTransitionOfficialFulfillment(orderID:expectedParentStatus:action:note:commandID:completion:));

- (void)initializeAndTransitionOfficialFulfillmentForOrderID:(NSString *)orderID
                                          expectedParentStatus:(NSString *)expectedParentStatus
                                                        action:(NSString *)action
                                                          note:(NSString *)note
                                                     itemReview:(nullable NSArray<NSDictionary<NSString *, id> *> *)itemReview
                             commandID:(NSString *)commandID
                                                    completion:(void(^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion
    NS_SWIFT_NAME(initializeAndTransitionOfficialFulfillment(orderID:expectedParentStatus:action:note:itemReview:commandID:completion:));

/// Mirrors the callable's canonical `payments.manage` authorization gate.
- (BOOL)canAdminOverride NS_SWIFT_NAME(canAdminOverride());

+ (NSArray<NSString *> *)allowedOverrideTargetsForStatus:(NSString *)currentStatus
    NS_SWIFT_NAME(allowedOverrideTargets(forStatus:));

+ (BOOL)isOfficialPlatformFulfillment:(nullable PPFulfillmentRecord *)record
    NS_SWIFT_NAME(isOfficialPlatformFulfillment(_:));

+ (NSArray<NSString *> *)availableOfficialActionsForStatus:(NSString *)currentStatus
    NS_SWIFT_NAME(availableOfficialActions(forStatus:));
@end

NS_ASSUME_NONNULL_END
