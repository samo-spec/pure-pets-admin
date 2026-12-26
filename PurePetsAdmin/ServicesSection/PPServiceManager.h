//
//  PPServiceManager.h
//  PurePetsAdmin
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class PPServiceModel, FIRDocumentSnapshot;
@protocol FIRListenerRegistration;

FOUNDATION_EXPORT NSString * const PPServiceOfficialOwnerID;
typedef NS_ENUM(NSInteger, PPServiceCatalogScope) {
    PPServiceCatalogScopeOfficial,
    PPServiceCatalogScopePartners,
    PPServiceCatalogScopeUnassigned,
};

// A command whose server outcome could not yet be confirmed. The accepted
// flag distinguishes a validated receipt from an incomplete response.
FOUNDATION_EXPORT NSString * const PPServiceManagerErrorDomain;
FOUNDATION_EXPORT NSInteger const PPServiceCommandAwaitingConfirmationCode;
FOUNDATION_EXPORT NSString * const PPServiceCommandIDKey;
FOUNDATION_EXPORT NSString * const PPServiceCommandRevisionKey;
FOUNDATION_EXPORT NSString * const PPServiceCommandAcceptedKey;

typedef void (^PPServiceVoidBlock)(NSError * _Nullable error);
typedef void (^PPServiceArrayBlock)(NSArray<PPServiceModel *> * _Nullable services, NSError * _Nullable error);
typedef void (^PPServicePageBlock)(NSArray<PPServiceModel *> * _Nullable services,
                                   FIRDocumentSnapshot * _Nullable cursor, NSError * _Nullable error);
typedef void (^PPServiceModelBlock)(PPServiceModel * _Nullable service, NSError * _Nullable error);

@interface PPServiceManager : NSObject

+ (instancetype)sharedManager NS_SWIFT_NAME(shared());

- (BOOL)currentAdminCanManageServices;
- (BOOL)currentAdminCanReceiveServiceNotifications;
- (BOOL)currentAdminCanReadServices;

- (id<FIRListenerRegistration> _Nullable)observeAllServices:(PPServiceArrayBlock)onChange;
- (void)fetchAllServicesWithCompletion:(PPServiceArrayBlock)completion;
- (void)fetchServiceByID:(NSString *)serviceID completion:(PPServiceModelBlock)completion NS_SWIFT_NAME(fetchService(byID:completion:));

- (id<FIRListenerRegistration> _Nullable)observeServicePageForScope:(PPServiceCatalogScope)scope
    limit:(NSInteger)limit onChange:(PPServicePageBlock)onChange NS_SWIFT_NAME(observeServicePage(scope:limit:onChange:));
- (void)fetchServicePageForScope:(PPServiceCatalogScope)scope afterDocument:(FIRDocumentSnapshot *)cursor
    limit:(NSInteger)limit completion:(PPServicePageBlock)completion NS_SWIFT_NAME(fetchServicePage(scope:after:limit:completion:));
- (void)fetchServiceBusinessNameForOwnerID:(NSString *)ownerID completion:(void (^)(NSString * _Nullable name))completion
    NS_SWIFT_NAME(fetchServiceBusinessName(ownerID:completion:));

+ (BOOL)administrativeState:(PPServiceModel *)observed matchesService:(PPServiceModel *)candidate;

- (void)saveService:(PPServiceModel *)service
            editing:(BOOL)editing
              image:(nullable UIImage *)image
      galleryImages:(NSArray<UIImage *> *)galleryImages
          auditNote:(nullable NSString *)auditNote
         completion:(PPServiceVoidBlock)completion
    NS_SWIFT_NAME(saveService(_:editing:image:galleryImages:auditNote:completion:));

- (void)addService:(PPServiceModel *)service
             image:(nullable UIImage *)image
         auditNote:(nullable NSString *)auditNote
        completion:(PPServiceVoidBlock)completion;

- (void)updateService:(PPServiceModel *)service
                image:(nullable UIImage *)image
            auditNote:(nullable NSString *)auditNote
           completion:(PPServiceVoidBlock)completion;

- (void)updateAdministrativeStateForService:(PPServiceModel *)service
                                  auditNote:(nullable NSString *)auditNote
                                 completion:(PPServiceVoidBlock)completion;

- (void)updateAdministrativeStateForService:(PPServiceModel *)service
                            expectedService:(PPServiceModel *)expected
                                  auditNote:(nullable NSString *)auditNote
                                 completion:(PPServiceVoidBlock)completion;

/// Returns the model from the receipt-bound server read, with no second read.
- (void)saveAdministrativeStateForService:(PPServiceModel *)service
                          expectedService:(PPServiceModel *)expected
                                auditNote:(nullable NSString *)auditNote
                               completion:(PPServiceModelBlock)completion;

- (void)setDisabled:(BOOL)disabled
       forServiceID:(NSString *)serviceID
          auditNote:(nullable NSString *)auditNote
         completion:(PPServiceVoidBlock)completion;

- (void)setDisabled:(BOOL)disabled
       forServiceID:(NSString *)serviceID
    expectedService:(nullable PPServiceModel *)expected
          auditNote:(nullable NSString *)auditNote
         completion:(PPServiceVoidBlock)completion;

- (void)setBlocked:(BOOL)blocked
      forServiceID:(NSString *)serviceID
         auditNote:(nullable NSString *)auditNote
        completion:(PPServiceVoidBlock)completion;

- (void)setBlocked:(BOOL)blocked
      forServiceID:(NSString *)serviceID
   expectedService:(nullable PPServiceModel *)expected
         auditNote:(nullable NSString *)auditNote
        completion:(PPServiceVoidBlock)completion;

- (void)archiveServiceID:(NSString *)serviceID
               auditNote:(nullable NSString *)auditNote
              completion:(PPServiceVoidBlock)completion;

- (void)archiveServiceID:(NSString *)serviceID
         expectedService:(nullable PPServiceModel *)expected
               auditNote:(nullable NSString *)auditNote
              completion:(PPServiceVoidBlock)completion;

- (void)restoreServiceID:(NSString *)serviceID
               auditNote:(nullable NSString *)auditNote
              completion:(PPServiceVoidBlock)completion;

- (void)restoreServiceID:(NSString *)serviceID
         expectedService:(nullable PPServiceModel *)expected
               auditNote:(nullable NSString *)auditNote
              completion:(PPServiceVoidBlock)completion;

- (void)deleteServicePermanently:(NSString *)serviceID
                       auditNote:(nullable NSString *)auditNote
                      completion:(PPServiceVoidBlock)completion;

- (void)deleteServicePermanently:(NSString *)serviceID
                 expectedService:(nullable PPServiceModel *)expected
                       auditNote:(nullable NSString *)auditNote
                      completion:(PPServiceVoidBlock)completion;

#pragma mark - Service Requests & Dispute Resolution

- (id<FIRListenerRegistration> _Nullable)observeServiceRequests:(void (^)(NSArray<NSDictionary<NSString *, id> *> * _Nullable requests, NSError * _Nullable error))onChange
    NS_SWIFT_NAME(observeServiceRequests(_:));

- (nullable id<FIRListenerRegistration>)observeRequestLane:(NSString *)lane limit:(NSInteger)limit
    onChange:(void (^)(NSArray<NSDictionary<NSString *, id> *> * _Nullable, NSError * _Nullable))onChange
    NS_SWIFT_NAME(observeRequestLane(_:limit:onChange:));
- (nullable id<FIRListenerRegistration>)observeRequestLane:(NSString *)lane limit:(NSInteger)limit
    requestID:(nullable NSString *)requestID
    onChange:(void (^)(NSArray<NSDictionary<NSString *, id> *> * _Nullable, NSError * _Nullable))onChange
    NS_SWIFT_NAME(observeRequestLane(_:limit:requestID:onChange:));
- (void)loadRequestHistory:(NSString *)requestID
    completion:(void (^)(NSArray<NSDictionary<NSString *, id> *> *, NSError * _Nullable))completion
    NS_SWIFT_NAME(loadRequestHistory(_:completion:));

- (void)operateRequest:(NSString *)requestID operation:(NSString *)operation revision:(NSInteger)revision
    completion:(PPServiceVoidBlock)completion NS_SWIFT_NAME(operateRequest(_:operation:revision:completion:));

- (void)resolveServiceRequestID:(NSString *)requestID
               expectedRevision:(NSInteger)expectedRevision
               resolutionStatus:(NSString *)resolutionStatus
                 resolutionNote:(NSString *)resolutionNote
                     completion:(PPServiceVoidBlock)completion
    NS_SWIFT_NAME(resolveServiceRequest(id:expectedRevision:resolutionStatus:resolutionNote:completion:));

@end

NS_ASSUME_NONNULL_END
