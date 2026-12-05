//
//  AdminService.h
//  PurePetsAdmin
//
//  Created by Mohammed Ahmed on 06/09/2025.
//


// In AdminService.h
#import <Foundation/Foundation.h>
#import "PPRolePermission.h"
#import "PPStaffAuth.h"

NS_ASSUME_NONNULL_BEGIN
typedef void (^AdminServiceCompletion)(NSDictionary * _Nullable result, NSError * _Nullable error);

@interface AdminService : NSObject

#pragma mark - Staff Management (new — calls staff Cloud Functions)

+ (void)createStaffMemberWithEmail:(NSString *)email
                              name:(NSString *)name
                          password:(NSString *)password
                              role:(PPStaffRole)role
                       permissions:(nullable NSArray<NSString *> *)permissions
                             scope:(nullable NSDictionary *)scope
                        completion:(AdminServiceCompletion)completion;

+ (void)assignExistingUserAsStaff:(NSString *)uid
                             role:(PPStaffRole)role
                      permissions:(nullable NSArray<NSString *> *)permissions
                            scope:(nullable NSDictionary *)scope
                       completion:(AdminServiceCompletion)completion;

+ (void)updateStaffMember:(NSString *)uid
                  updates:(NSDictionary *)updates
               completion:(AdminServiceCompletion)completion;

+ (void)disableStaffMember:(NSString *)uid
                completion:(AdminServiceCompletion)completion;

/// Revision-aware form used by current IAM surfaces. The legacy selector above
/// remains for Objective-C compatibility and resolves the canonical revision
/// before issuing the same command.
+ (void)disableStaffMember:(NSString *)uid
          expectedRevision:(NSInteger)expectedRevision
                completion:(AdminServiceCompletion)completion;

+ (void)downgradeStaffMemberToUser:(NSString *)uid
                        completion:(AdminServiceCompletion)completion
    NS_SWIFT_NAME(downgradeStaffMemberToUser(_:completion:));

+ (void)downgradeStaffMemberToUser:(NSString *)uid
                  expectedRevision:(NSInteger)expectedRevision
                        completion:(AdminServiceCompletion)completion
    NS_SWIFT_NAME(downgradeStaffMemberToUser(_:expectedRevision:completion:));

#pragma mark - User Access Management (new)

+ (void)createCustomerAccountWithName:(NSString *)name
                                email:(NSString *)email
                                phone:(nullable NSString *)phone
                             password:(NSString *)password
                        initialStatus:(nullable NSString *)initialStatus
                           isVerified:(BOOL)isVerified
                           completion:(AdminServiceCompletion)completion;

+ (void)updateUserFeatures:(NSString *)uid
                  features:(NSDictionary *)features
                completion:(AdminServiceCompletion)completion;

+ (void)updateUserRestrictions:(NSString *)uid
                  restrictions:(NSDictionary *)restrictions
                    completion:(AdminServiceCompletion)completion;

+ (void)updateUserStatus:(NSString *)uid
                  status:(NSString *)status
              completion:(AdminServiceCompletion)completion;

+ (void)updateUserStatus:(NSString *)uid
                  status:(NSString *)status
                  reason:(nullable NSString *)reason
                duration:(nullable NSString *)duration
              completion:(AdminServiceCompletion)completion;

+ (void)updateUserSubscription:(NSString *)uid
                  subscription:(NSDictionary *)subscription
                    completion:(AdminServiceCompletion)completion;

+ (void)updateUserVerified:(NSString *)uid
                  verified:(BOOL)verified
                completion:(AdminServiceCompletion)completion;

@end

NS_ASSUME_NONNULL_END
