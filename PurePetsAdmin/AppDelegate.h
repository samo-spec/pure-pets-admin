//
//  AppDelegate.h
//  PurePetsAdmin
//
//  Created by Mohammed Ahmed on 20/08/2025.
//

#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <FirebaseMessaging/FIRMessaging.h>

@class PPAdminNotificationContext, NotificationModel;

@interface AppDelegate : UIResponder <UIApplicationDelegate, FIRMessagingDelegate, UNUserNotificationCenterDelegate>

@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) NSString *fcmToken;

+ (BOOL)pp_isNotificationPayloadRoutable:(NSDictionary *)payload;
+ (PPAdminNotificationContext * _Nullable)pp_notificationContextForResponse:(UNNotificationResponse * _Nullable)response;
+ (PPAdminNotificationContext * _Nullable)pp_notificationContextForUID:(NSString * _Nonnull)uid;
+ (PPAdminNotificationContext * _Nullable)pp_notificationContextForInbox:(NotificationModel * _Nonnull)model uid:(NSString * _Nonnull)uid;
+ (NSString *)pp_subscriptionProfileFromNotificationPayload:(NSDictionary *)payload;
+ (NSString *)pp_partnerApplicationIDFromNotificationPayload:(NSDictionary *)payload;
+ (NSString *)pp_deliveryAccessRequestUIDFromNotificationPayload:(NSDictionary *)payload;
+ (NSString *)pp_supportThreadIDFromNotificationPayload:(NSDictionary *)payload;

@end
