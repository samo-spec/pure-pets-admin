//
//  SceneDelegate.h
//  PurePetsAdmin
//
//  Created by Mohammed Ahmed on 20/08/2025.
//

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, AppRoot) { AppRootSplash, AppRootLogin, AppRootDashboard };

FOUNDATION_EXTERN NSString * const PPAdminRouteToPaymentOrderNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToPaymentOrderIDUserInfoKey;
FOUNDATION_EXTERN NSString * const PPAdminRouteToProviderApplicationNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToDeliveryAccessRequestNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToSupportThreadNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToOrderSupportRequestNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToServiceRequestNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToAdoptionCaseNotification;
FOUNDATION_EXTERN NSString * const PPAdminRouteToModerationReportNotification;
FOUNDATION_EXPORT BOOL PPAdminLoginInProgress(void);
FOUNDATION_EXPORT void PPAdminSetLoginInProgress(BOOL inProgress);

/// Opaque identity captured once when a notification enters the app.
NS_ASSUME_NONNULL_BEGIN
@interface PPAdminNotificationContext : NSObject
@property (nonatomic, copy, readonly) NSString *targetUID;
@property (nonatomic, assign, readonly) NSUInteger sessionEpoch;
@property (nonatomic, copy, readonly) NSString *notificationID;
@property (nonatomic, copy, readonly) NSString *orderID;
@property (nonatomic, copy, readonly) NSString *requestID;
@property (nonatomic, assign, readonly) BOOL isOrderSupport;
@property (nonatomic, assign, readonly) BOOL isServiceRequest;
@property (nonatomic, copy, readonly) NSString *adoptionCaseType;
@property (nonatomic, copy, readonly) NSString *adoptionCaseID;
@property (nonatomic, copy, readonly) NSString *moderationReportType;
@property (nonatomic, copy, readonly) NSString *moderationReportRef;
@property (nonatomic, assign, readonly) BOOL prefersSupport;
@property (nonatomic, assign, readonly) BOOL fromInbox;
@property (nonatomic, readonly) BOOL isCurrent;
- (void)acknowledgeIfCurrent;
@end
NS_ASSUME_NONNULL_END

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>

@property (strong, nonatomic) UIWindow * window;

- (void)reloadRootViewControllerForLanguageChange;
@end
