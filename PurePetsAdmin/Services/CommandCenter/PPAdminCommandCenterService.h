#import <Foundation/Foundation.h>

@class PPAdminSessionSnapshot;
@class PPPaymentAdminRecord;

NS_ASSUME_NONNULL_BEGIN

NS_SWIFT_SENDABLE
@interface PPAdminCommandSnapshot : NSObject

@property (nonatomic, copy) NSString *diagnosticTraceID;
@property (nonatomic, strong) NSDate *generatedAt;
@property (nonatomic, assign) NSInteger activeOrdersCount;
@property (nonatomic, assign) NSInteger awaitingFulfillmentCount;
@property (nonatomic, assign) NSInteger activeDeliveryCount;
@property (nonatomic, assign) NSInteger pendingProviderApplicationCount;
@property (nonatomic, assign) NSInteger adsCount;
@property (nonatomic, assign) NSInteger usersCount;
@property (nonatomic, assign) NSInteger accessoriesCount;
@property (nonatomic, copy) NSArray<NSString *> *requestedAreas;
@property (nonatomic, copy) NSArray<NSString *> *failedAreas;
@property (nonatomic, copy) NSArray<NSString *> *partialAreas;

@end

typedef void (^PPAdminCommandSnapshotCompletion)(PPAdminCommandSnapshot *snapshot) NS_SWIFT_SENDABLE;

typedef void (^PPAdminDeskSnapshotCompletion)(PPAdminCommandSnapshot *snapshot,
                                               NSArray<PPPaymentAdminRecord *> * _Nullable recentOrders) NS_SWIFT_SENDABLE;

@interface PPAdminCommandCenterService : NSObject

+ (instancetype)shared;
- (void)loadSnapshotForSession:(PPAdminSessionSnapshot *)session
                    completion:(PPAdminCommandSnapshotCompletion)completion
    NS_SWIFT_NAME(loadSnapshot(for:completion:));

/// Reuse the authorized first page. A nil branch disables previews, an empty
/// branch is accepted only for staff with global scope. A nil result means no
/// preview was authorized/available. An empty array means a confirmed empty page.
- (void)loadSnapshotForSession:(PPAdminSessionSnapshot *)session
                  deskBranchID:(nullable NSString *)deskBranchID
                    completion:(PPAdminDeskSnapshotCompletion)completion
    NS_SWIFT_NAME(loadSnapshot(for:deskBranchID:completion:));

@end

NS_ASSUME_NONNULL_END
