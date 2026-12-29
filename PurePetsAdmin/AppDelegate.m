//
//  AppDelegate.m
//  PurePetsAdmin
//
//  Created by Mohammed Ahmed on 20/08/2025.
//

#import "AppDelegate.h"
#import "NotificationsSection/NotificationModel.h"
#import "NotificationsSection/PPNewOrderAlertRepeat.h"
#import "PPDriverWorkspaceViewController.h"
#import "Development/PPLocalCreditEmulator.h"
#import "SceneDelegate.h"
#import "ServicesSection/PPServiceManager.h"
#import <sys/utsname.h>
#import <CommonCrypto/CommonDigest.h>
#import "FirebaseInstallations/FIRInstallations.h"
#import <GoogleSignIn/GoogleSignIn.h>
@import Firebase;
@import FirebaseAuth;
@import FirebaseFunctions;
@import FirebaseMessaging;
 
#import "PurePetsAdmin-Swift.h"
// AppDelegate.m
#if DEBUG
#import <Foundation/Foundation.h>
#endif

static NSString * const PPAdminRemotePaymentOrderRouteKey = @"payments_order";
static NSString * const PPAdminNotificationV2AppID = @"admin_ios";
static NSString * const PPAdminNotificationV2BindingDefaultsKey = @"PPNotificationV2AdminBindingV1";
static NSTimeInterval const PPAdminNotificationLeaseRefreshLeadTimeMillis = 24.0 * 60.0 * 60.0 * 1000.0;
// Revalidate on foreground even when a locally cached lease looks live: FCM
// hygiene or a server-side account/installation transition may have revoked it.
static NSTimeInterval const PPAdminNotificationBindingRecheckSeconds = 300.0;

static UIViewController *PPAdminLegacyCompatibleLoginRootController(void)
{
    return [PPProLoginHostingController new];
}

static NSString *PPAdminRouteTrimmedString(id value)
{
    if (![value isKindOfClass:NSString.class]) return @"";
    return [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *PPAdminFCMTokenHash(NSString *token)
{
    NSData *data = [token dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length == 0) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static NSString *PPAdminNotificationEnvironment(void)
{
    NSString *configuredEnvironment = [PPAdminRouteTrimmedString(
        [NSBundle.mainBundle objectForInfoDictionaryKey:@"PPNotificationsEnvironment"]
    ) lowercaseString];
    if ([configuredEnvironment isEqualToString:@"sandbox"] ||
        [configuredEnvironment isEqualToString:@"production"]) {
        return configuredEnvironment;
    }

    // Admin uses the production Firebase project in every build configuration.
    // Notifications V2 treats this as its logical event audience, independent
    // from whether APNs issued a development or production device token.
    return @"production";
}

static NSString *PPAdminCurrentDeviceModel(void)
{
    struct utsname systemInfo;
    if (uname(&systemInfo) != 0) {
        return PPAdminRouteTrimmedString(UIDevice.currentDevice.model);
    }
    return [NSString stringWithCString:systemInfo.machine encoding:NSUTF8StringEncoding] ?: @"";
}

static BOOL PPAdminPayloadTargetsOtherApp(NSDictionary *payload)
{
    NSDictionary *safePayload = [payload isKindOfClass:NSDictionary.class] ? payload : @{};
    NSDictionary *meta = [safePayload[@"meta"] isKindOfClass:NSDictionary.class] ? safePayload[@"meta"] : @{};
    id rawTargetApp = safePayload[@"targetApp"] ?: safePayload[@"targetAppId"] ?: safePayload[@"appId"];
    if (!rawTargetApp) rawTargetApp = meta[@"targetApp"] ?: meta[@"targetAppId"] ?: meta[@"appId"];
    NSString *targetApp = [PPAdminRouteTrimmedString(rawTargetApp) lowercaseString];
    if (targetApp.length > 0) return ![targetApp isEqualToString:PPAdminNotificationV2AppID];

    id rawTargets = safePayload[@"targetApps"] ?: meta[@"targetApps"];
    if ([rawTargets isKindOfClass:NSString.class]) {
        NSData *jsonData = [(NSString *)rawTargets dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
        rawTargets = parsed ?: rawTargets;
    }
    if ([rawTargets isKindOfClass:NSArray.class]) {
        BOOL includesAdmin = NO;
        BOOL hasAnyTarget = NO;
        for (id rawTarget in (NSArray *)rawTargets) {
            NSString *target = [PPAdminRouteTrimmedString(rawTarget) lowercaseString];
            if (target.length == 0) continue;
            hasAnyTarget = YES;
            if ([target isEqualToString:[PPAdminNotificationV2AppID lowercaseString]]) includesAdmin = YES;
        }
        return hasAnyTarget && !includesAdmin;
    }
    return NO;
}

static NSString *PPAdminPartnerApplicationIDFromPayload(NSDictionary *payload)
{
    NSDictionary *safePayload = [payload isKindOfClass:NSDictionary.class] ? payload : @{};
    NSDictionary *meta = [safePayload[@"meta"] isKindOfClass:NSDictionary.class] ? safePayload[@"meta"] : @{};
    NSString *eventType = PPAdminRouteTrimmedString(safePayload[@"eventType"]);
    if (eventType.length == 0) eventType = PPAdminRouteTrimmedString(meta[@"eventType"]);
    if (eventType.length == 0) eventType = PPAdminRouteTrimmedString(safePayload[@"notificationType"]);
    if (eventType.length == 0) eventType = PPAdminRouteTrimmedString(meta[@"notificationType"]);
    if (eventType.length == 0) eventType = PPAdminRouteTrimmedString(safePayload[@"type"]);
    if (eventType.length == 0) eventType = PPAdminRouteTrimmedString(meta[@"type"]);

    NSString *lifecycleEvent = PPAdminRouteTrimmedString(safePayload[@"lifecycleEvent"]);
    if (lifecycleEvent.length == 0) lifecycleEvent = PPAdminRouteTrimmedString(meta[@"lifecycleEvent"]);
    NSString *route = PPAdminRouteTrimmedString(safePayload[@"route"]);
    if (route.length == 0) route = PPAdminRouteTrimmedString(meta[@"route"]);
    NSString *contextType = PPAdminRouteTrimmedString(safePayload[@"contextType"]);
    if (contextType.length == 0) contextType = PPAdminRouteTrimmedString(meta[@"contextType"]);

    if ((eventType.length > 0 && ![eventType isEqualToString:@"staff.provider.lifecycle_alert"]) ||
        ![lifecycleEvent isEqualToString:@"partner.application_submitted"] ||
        ![route isEqualToString:@"providers/review"] ||
        ![contextType isEqualToString:@"partner_application"]) {
        return @"";
    }

    NSString *applicationID = PPAdminRouteTrimmedString(safePayload[@"applicationId"]);
    if (applicationID.length == 0) applicationID = PPAdminRouteTrimmedString(meta[@"applicationId"]);
    if (applicationID.length == 0) applicationID = PPAdminRouteTrimmedString(safePayload[@"contextId"]);
    if (applicationID.length == 0) applicationID = PPAdminRouteTrimmedString(meta[@"contextId"]);
    if (applicationID.length == 0 || applicationID.length > 200 || [applicationID containsString:@"/"]) return @"";
    if ([applicationID rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return @"";
    return applicationID;
}

static BOOL PPAdminPayloadHasSupportedSchema(NSDictionary *payload)
{
    NSDictionary *safePayload = [payload isKindOfClass:NSDictionary.class] ? payload : @{};
    NSDictionary *meta = [safePayload[@"meta"] isKindOfClass:NSDictionary.class] ? safePayload[@"meta"] : @{};
    id rawSchema = safePayload[@"schemaVersion"] ?: meta[@"schemaVersion"];
    if (!rawSchema) return YES;

    NSString *schema = @"";
    if ([rawSchema isKindOfClass:NSString.class]) {
        schema = [PPAdminRouteTrimmedString(rawSchema) lowercaseString];
    } else if ([rawSchema isKindOfClass:NSNumber.class]) {
        schema = [[(NSNumber *)rawSchema stringValue] lowercaseString];
    }
    if (schema.length == 0) return NO;

    static NSSet<NSString *> *supportedSchemas;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        supportedSchemas = [NSSet setWithArray:@[@"1", @"2", @"order.lifecycle.v1", @"order.fulfillment.v1"]];
    });
    return [supportedSchemas containsObject:schema];
}

static NSString *PPAdminPaymentOrderIDFromRemoteNotification(NSDictionary *userInfo)
{
    NSDictionary *safeUserInfo = [userInfo isKindOfClass:NSDictionary.class] ? userInfo : @{};
    NSDictionary *meta = [safeUserInfo[@"meta"] isKindOfClass:NSDictionary.class] ? safeUserInfo[@"meta"] : @{};
    NSString *route = PPAdminRouteTrimmedString(safeUserInfo[@"route"] ?: meta[@"route"]);
    NSString *orderID = PPAdminRouteTrimmedString(safeUserInfo[@"orderId"] ?: meta[@"orderId"]);
    if (orderID.length == 0) orderID = PPAdminRouteTrimmedString(safeUserInfo[@"orderID"] ?: meta[@"orderID"]);
    if (orderID.length == 0) return @"";
    if (route.length == 0 || [route isEqualToString:PPAdminRemotePaymentOrderRouteKey]) {
        return orderID;
    }
    return @"";
}

@interface AppDelegate ()
@property (nonatomic, assign) FIRAuthStateDidChangeListenerHandle authStateHandle;
@property (nonatomic, copy) NSString *apnsTokenHexString;
@property (nonatomic, assign) BOOL notificationV2RegistrationInFlight;
@property (nonatomic, assign) BOOL notificationV2RegistrationNeedsForegroundRetry;
@property (nonatomic, assign) NSTimeInterval notificationV2LastRenewalAt;
@property (nonatomic, copy) NSString *notificationV2PendingReason;
@property (atomic, assign) BOOL notificationV2LogoutBarrierActive;
@property (atomic, assign) NSUInteger notificationV2LifecycleEpoch;
@property (nonatomic, copy) NSString *notificationSessionUID;
@property (nonatomic, strong) NSMutableArray *notificationV2LogoutBarrierWaiters;

- (void)pp_attemptAdminNotificationV2RegistrationForReason:(NSString *)reason;
- (void)pp_finishAdminNotificationV2RegistrationCycle;
- (void)pp_releaseNotificationV2LogoutBarrierWaiters;
- (BOOL)pp_hasCurrentAdminNotificationV2BindingForUID:(NSString *)uid;
- (void)pp_syncCachedNotificationV2BindingToRepeatStateForUID:(NSString *)uid;
- (void)pp_handleAdminApplicationDidBecomeActive:(NSNotification *)notification;
- (void)pp_handleAdminApplicationDidLeaveForeground:(NSNotification *)notification;
- (BOOL)pp_adminNotificationV2RegistrationIsCurrentForUID:(NSString *)uid epoch:(NSUInteger)epoch;
- (void)pp_compensateStaleAdminNotificationV2Registration:(NSDictionary *)response
                                                       uid:(NSString *)uid
                                            installationId:(NSString *)installationId
                                                environment:(NSString *)environment
                                                 completion:(dispatch_block_t)completion;
@end

static __weak AppDelegate *PPAdminNotificationDelegate;

@interface PPAdminNotificationContext ()
@property (nonatomic, copy, readwrite) NSString *targetUID;
@property (nonatomic, assign, readwrite) NSUInteger sessionEpoch;
@property (nonatomic, copy, readwrite) NSString *notificationID;
@property (nonatomic, copy, readwrite) NSString *orderID;
@property (nonatomic, copy, readwrite) NSString *requestID;
@property (nonatomic, assign, readwrite) BOOL isOrderSupport;
@property (nonatomic, assign, readwrite) BOOL isServiceRequest;
@property (nonatomic, copy, readwrite) NSString *adoptionCaseType;
@property (nonatomic, copy, readwrite) NSString *adoptionCaseID;
@property (nonatomic, copy, readwrite) NSString *moderationReportType;
@property (nonatomic, copy, readwrite) NSString *moderationReportRef;
@property (nonatomic, assign, readwrite) BOOL prefersSupport;
@property (nonatomic, assign, readwrite) BOOL fromInbox;
@property (nonatomic, assign) BOOL acknowledgmentSent;
@end

@implementation PPAdminNotificationContext
- (BOOL)isCurrent {
    AppDelegate *app = PPAdminNotificationDelegate;
    return app && !app.notificationV2LogoutBarrierActive &&
        self.sessionEpoch == app.notificationV2LifecycleEpoch && self.targetUID.length > 0 &&
        [self.targetUID isEqualToString:[FIRAuth auth].currentUser.uid];
}

// Only called after a successful, authorized destination read. The callable
// resolves the authenticated recipient's own inbox and is idempotent.
- (void)acknowledgeIfCurrent {
    if (!self.isCurrent || self.acknowledgmentSent || !self.notificationID.length ||
        [self.notificationID isEqualToString:@"."] || [self.notificationID isEqualToString:@".."] ||
        self.notificationID.length > 500 || [self.notificationID containsString:@"/"]) return;
    self.acknowledgmentSent = YES;
    FIRHTTPSCallable *callable = [[FIRFunctions functionsForRegion:@"us-central1"] HTTPSCallableWithName:@"staffNotificationInboxReadAck"];
    [callable callWithObject:@{@"notificationId": self.notificationID} completion:^(__unused FIRHTTPSCallableResult *result, NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{ self.acknowledgmentSent = NO; });
    }];
}
@end

@implementation AppDelegate

+ (PPAdminNotificationContext *)pp_contextForPayload:(NSDictionary *)payload allowRestoring:(BOOL)allowRestoring
{
    AppDelegate *app = PPAdminNotificationDelegate;
    if (!app || app.notificationV2LogoutBarrierActive || ![payload isKindOfClass:NSDictionary.class] ||
        !PPAdminPayloadHasSupportedSchema(payload) || PPAdminPayloadTargetsOtherApp(payload)) return nil;
    NSUInteger epoch = app.notificationV2LifecycleEpoch;
    NSDictionary *meta = [payload[@"meta"] isKindOfClass:NSDictionary.class] ? payload[@"meta"] : @{};
    NSString *uid = @"";
    for (NSDictionary *source in @[payload, meta]) {
        for (NSString *key in @[@"targetUid", @"targetUID", @"targetUserID", @"targetUserId"]) {
            if (!source[key]) continue;
            NSString *value = PPAdminRouteTrimmedString(source[key]);
            if (!value.length || value.length > 128 || [value containsString:@"/"] ||
                (uid.length && ![uid isEqualToString:value])) return nil;
            uid = value;
        }
    }
    NSString *active = [FIRAuth auth].currentUser.uid;
    NSString *schema = PPAdminRouteTrimmedString([(payload[@"schemaVersion"] ?: meta[@"schemaVersion"]) description]);
    // V2 is addressed. A legacy unaddressed message may only bind to an
    // already authenticated account, never the next user who signs in.
    if (!uid.length && [schema isEqualToString:@"2"]) return nil;
    if (!uid.length) uid = active;
    if (!uid.length || (!active.length && !allowRestoring) ||
        (active.length && ![active isEqualToString:uid])) return nil;
    PPAdminNotificationContext *context = [PPAdminNotificationContext new];
    context.targetUID = uid;
    context.adoptionCaseType = @"";
    context.adoptionCaseID = @"";
    context.moderationReportType = @"";
    context.moderationReportRef = @"";
    context.sessionEpoch = epoch;
    context.notificationID = PPAdminRouteTrimmedString(payload[@"notificationId"] ?: meta[@"notificationId"]);
    context.orderID = PPAdminRouteTrimmedString(payload[@"orderId"] ?: meta[@"orderId"] ?: payload[@"orderID"] ?: meta[@"orderID"]);
    context.requestID = PPAdminRouteTrimmedString(payload[@"requestId"] ?: meta[@"requestId"]);
    NSString *route = PPAdminRouteTrimmedString(payload[@"route"] ?: meta[@"route"]);
    NSString *eventType = PPAdminRouteTrimmedString(payload[@"eventType"] ?: meta[@"eventType"]);
    NSString *scope = PPAdminRouteTrimmedString(payload[@"scope"] ?: meta[@"scope"]);
    // A report tap is a reference into the signed-in reviewer's live queue.
    // Older alerts do not carry a private case reference and retain their inbox behavior.
    if ([context.notificationID hasPrefix:@"review_"] &&
        ([route isEqual:@"moderation"] || [eventType isEqual:@"staff.chat.report_created"])) {
        NSString *kind = PPAdminRouteTrimmedString(payload[@"contextType"] ?: meta[@"contextType"]);
        NSString *reference = PPAdminRouteTrimmedString(payload[@"contextId"] ?: meta[@"contextId"]);
        NSString *actor = [@"staff:" stringByAppendingString:uid];
        NSCharacterSet *invalidHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
        if (![schema isEqual:@"2"] || ![scope isEqual:@"staff.moderation"] || ![route isEqual:@"moderation"] ||
            ![eventType isEqual:@"staff.chat.report_created"] ||
            !([kind isEqual:@"content_report"] || [kind isEqual:@"chat_report"]) ||
            reference.length != 64 || [reference rangeOfCharacterFromSet:invalidHex].location != NSNotFound ||
            ![context.notificationID isEqual:[@"review_" stringByAppendingString:reference]] ||
            ![PPAdminRouteTrimmedString(payload[@"targetApp"]) isEqual:PPAdminNotificationV2AppID] ||
            ![PPAdminRouteTrimmedString(payload[@"targetActorKey"] ?: meta[@"targetActorKey"]) isEqual:actor] ||
            ![PPAdminRouteTrimmedString(payload[@"environment"] ?: meta[@"environment"]) isEqual:PPAdminNotificationEnvironment()]) return nil;
        NSDictionary *expected = @{@"route": route, @"eventType": eventType, @"scope": scope,
            @"targetActorKey": actor, @"targetApp": PPAdminNotificationV2AppID,
            @"environment": PPAdminNotificationEnvironment(), @"contextType": kind,
            @"contextId": reference, @"notificationId": context.notificationID};
        for (NSDictionary *part in @[payload, meta]) {
            for (NSString *key in expected) {
                if (part[key] && ![PPAdminRouteTrimmedString(part[key]) isEqual:expected[key]]) return nil;
            }
            if (PPAdminRouteTrimmedString(part[@"providerId"]).length) return nil;
        }
        context.moderationReportType = kind;
        context.moderationReportRef = reference;
        return context;
    }
    if ([route isEqual:@"community/organization"] || [route isEqual:@"community/handover_issue"]) {
        NSString *kind = [route isEqual:@"community/organization"] ? @"organization" : @"handover_issue";
        NSString *key = [kind isEqual:@"organization"] ? @"organizationId" : @"applicationId";
        NSDictionary *data = [payload[@"data"] isKindOfClass:NSDictionary.class] ? payload[@"data"]
            : ([meta[@"data"] isKindOfClass:NSDictionary.class] ? meta[@"data"] : @{});
        NSString *caseID = PPAdminRouteTrimmedString(payload[key] ?: meta[key] ?: data[key]);
        if (![schema isEqual:@"2"] || ![scope isEqual:@"staff.community"] ||
            ![eventType isEqual:@"staff.community.alert"] ||
            ![PPAdminRouteTrimmedString([(payload[@"organizationProtocol"] ?: meta[@"organizationProtocol"] ?: data[@"organizationProtocol"]) description]) isEqual:@"1"] ||
            ![PPAdminRouteTrimmedString(payload[@"contextId"] ?: meta[@"contextId"] ?: data[@"contextId"]) isEqual:caseID] ||
            ![PPAdminRouteTrimmedString(payload[@"targetApp"]) isEqual:PPAdminNotificationV2AppID] ||
            ![PPAdminRouteTrimmedString(payload[@"targetActorKey"] ?: meta[@"targetActorKey"]) isEqual:[@"staff:" stringByAppendingString:uid]] ||
            ![PPAdminRouteTrimmedString(payload[@"environment"] ?: meta[@"environment"]) isEqual:PPAdminNotificationEnvironment()] ||
            ![PPAdminRouteTrimmedString(payload[@"contextType"] ?: meta[@"contextType"] ?: data[@"contextType"]) isEqual:kind] ||
            !caseID.length || !context.notificationID.length || [caseID containsString:@"/"]) return nil;
        for (NSDictionary *part in @[payload, meta, data]) {
            if ((part[key] && ![PPAdminRouteTrimmedString(part[key]) isEqual:caseID]) ||
                (part[@"organizationProtocol"] && ![[part[@"organizationProtocol"] description] isEqual:@"1"]) ||
                (part[@"route"] && ![PPAdminRouteTrimmedString(part[@"route"]) isEqual:route]) ||
                (part[@"scope"] && ![PPAdminRouteTrimmedString(part[@"scope"]) isEqual:scope]) ||
                (part[@"eventType"] && ![PPAdminRouteTrimmedString(part[@"eventType"]) isEqual:eventType]) ||
                (part[@"targetApp"] && ![PPAdminRouteTrimmedString(part[@"targetApp"]) isEqual:PPAdminNotificationV2AppID]) ||
                (part[@"targetActorKey"] && ![PPAdminRouteTrimmedString(part[@"targetActorKey"]) isEqual:[@"staff:" stringByAppendingString:uid]]) ||
                (part[@"environment"] && ![PPAdminRouteTrimmedString(part[@"environment"]) isEqual:PPAdminNotificationEnvironment()]) ||
                (part[@"contextId"] && ![PPAdminRouteTrimmedString(part[@"contextId"]) isEqual:caseID]) ||
                (part[@"contextType"] && ![PPAdminRouteTrimmedString(part[@"contextType"]) isEqual:kind]) ||
                PPAdminRouteTrimmedString(part[@"providerId"]).length) return nil;
        }
        context.adoptionCaseType = kind;
        context.adoptionCaseID = caseID;
        return context;
    }
    if ([route isEqualToString:@"service_request"] || [scope isEqualToString:@"staff.services"] ||
        [eventType isEqualToString:@"staff.service.request"]) {
        NSString *requestID = context.requestID;
        if (![schema isEqualToString:@"2"] || ![route isEqualToString:@"service_request"] ||
            ![eventType isEqualToString:@"staff.service.request"] || ![scope isEqualToString:@"staff.services"] ||
            ![PPAdminRouteTrimmedString(payload[@"targetApp"]) isEqualToString:PPAdminNotificationV2AppID] ||
            ![PPAdminRouteTrimmedString(payload[@"environment"] ?: meta[@"environment"]) isEqualToString:PPAdminNotificationEnvironment()] ||
            ![PPAdminRouteTrimmedString(payload[@"targetActorKey"] ?: meta[@"targetActorKey"]) isEqualToString:[@"staff:" stringByAppendingString:uid]] ||
            ![PPAdminRouteTrimmedString(payload[@"contextType"] ?: meta[@"contextType"]) isEqualToString:@"service_request"] ||
            ![PPAdminRouteTrimmedString(payload[@"contextId"] ?: meta[@"contextId"]) isEqualToString:requestID] ||
            PPAdminRouteTrimmedString(payload[@"providerId"] ?: meta[@"providerId"]).length ||
            !context.notificationID.length || context.notificationID.length > 500 || [context.notificationID containsString:@"/"] ||
            !requestID.length || requestID.length > 128 || [requestID containsString:@"/"] ||
            [requestID isEqualToString:@"."] || [requestID isEqualToString:@".."] ||
            ([requestID hasPrefix:@"__"] && [requestID hasSuffix:@"__"])) return nil;
        context.isServiceRequest = YES;
        return context;
    }
    context.prefersSupport = [PPAdminRouteTrimmedString(payload[@"route"] ?: meta[@"route"]) isEqualToString:@"order_support_request"];
    context.isOrderSupport = context.prefersSupport ||
        [PPAdminRouteTrimmedString(payload[@"contextType"] ?: meta[@"contextType"]) isEqualToString:@"order_support_request"] ||
        [PPAdminRouteTrimmedString(payload[@"eventType"] ?: meta[@"eventType"]) isEqualToString:@"staff.support.order_request_created"];
    return context;
}

+ (BOOL)pp_isNotificationPayloadRoutable:(NSDictionary *)payload
{
    return [self pp_contextForPayload:payload allowRestoring:NO].isCurrent;
}

+ (PPAdminNotificationContext *)pp_notificationContextForResponse:(UNNotificationResponse *)response
{
    if (!response || [response.actionIdentifier isEqualToString:UNNotificationDismissActionIdentifier]) return nil;
    UNNotificationRequest *request = response.notification.request;
    if ([PPNewOrderAlertRepeat isReminderRequest:request] &&
        ![PPNewOrderAlertRepeat isCurrentReminderRequest:request]) return nil;
    return [self pp_contextForPayload:request.content.userInfo allowRestoring:YES];
}

+ (PPAdminNotificationContext *)pp_notificationContextForUID:(NSString *)uid
{
    if (!uid.length) return nil;
    return [self pp_contextForPayload:@{@"targetUid": uid} allowRestoring:NO];
}

+ (PPAdminNotificationContext *)pp_notificationContextForInbox:(NotificationModel *)model uid:(NSString *)uid
{
    NSString *path = [NSString stringWithFormat:@"staff_users/%@/inbox/%@", uid, model.nid];
    if (!uid.length || !model.nid.length || [model.nid containsString:@"/"] ||
        ![model.sourcePath isEqualToString:path] ||
        (model.targetUserID.length && ![model.targetUserID isEqualToString:uid])) return nil;
    NSMutableDictionary *payload = [@{@"targetUid": uid, @"notificationId": model.nid,
                                       @"meta": model.meta ?: @{}} mutableCopy];
    if ([model.meta[@"route"] isEqual:@"service_request"] ||
        ([model.meta[@"route"] isEqual:@"moderation"] && [model.nid hasPrefix:@"review_"]) ||
        [model.meta[@"route"] isEqual:@"community/organization"] ||
        [model.meta[@"route"] isEqual:@"community/handover_issue"]) {
        NSArray *apps = model.meta[@"targetApps"];
        if (![apps isKindOfClass:NSArray.class] || ![apps containsObject:PPAdminNotificationV2AppID] ||
            ![model.meta[@"notificationId"] isEqual:model.nid] || ![model.targetUserID isEqual:uid]) return nil;
        payload[@"targetApp"] = PPAdminNotificationV2AppID;
    }
    PPAdminNotificationContext *context = [self pp_contextForPayload:payload allowRestoring:NO];
    context.fromInbox = YES;
    return context.isCurrent ? context : nil;
}

+ (NSString *)pp_subscriptionProfileFromNotificationPayload:(NSDictionary *)payload
{
    if (![payload isKindOfClass:NSDictionary.class] || PPAdminPayloadTargetsOtherApp(payload)) return @"";
    NSDictionary *meta = [payload[@"meta"] isKindOfClass:NSDictionary.class] ? payload[@"meta"] : @{};
    NSString *(^field)(NSString *) = ^NSString *(NSString *key) {
        return PPAdminRouteTrimmedString(payload[key] ?: meta[key]);
    };
    if (field(@"schemaVersion").length && !PPAdminPayloadHasSupportedSchema(payload)) return @"";
    NSString *event = field(@"eventType");
    if (!event.length) event = field(@"notificationType");
    if (!event.length) event = field(@"type");
    if (![event isEqual:@"staff.provider.lifecycle_alert"] ||
        ![field(@"route") isEqual:@"providers/subscriptions"] ||
        ![field(@"lifecycleEvent") isEqual:@"partner.subscription_submitted"] ||
        ![field(@"contextType") isEqual:@"provider_subscription"] ||
        ![field(@"subscriptionEvent") isEqual:@"submitted"]) return @"";
    NSString *profile = field(@"profileId");
    NSString *request = field(@"requestId");
    if (!profile.length || profile.length > 240 || !request.length || request.length > 128) return @"";
    for (NSString *identifier in @[profile, request]) {
        if ([identifier isEqual:@"."] || [identifier isEqual:@".."] || [identifier containsString:@"/"] ||
            [identifier rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return @"";
    }
    return profile;
}

+ (NSString *)pp_partnerApplicationIDFromNotificationPayload:(NSDictionary *)payload
{
    NSDictionary *safePayload = [payload isKindOfClass:NSDictionary.class] ? payload : @{};
    if (PPAdminPayloadTargetsOtherApp(safePayload)) return @"";
    NSDictionary *meta = [safePayload[@"meta"] isKindOfClass:NSDictionary.class] ? safePayload[@"meta"] : @{};
    NSString *schema = PPAdminRouteTrimmedString(safePayload[@"schemaVersion"] ?: meta[@"schemaVersion"]);
    if (schema.length > 0 && !PPAdminPayloadHasSupportedSchema(safePayload)) return @"";
    return PPAdminPartnerApplicationIDFromPayload(safePayload);
}

+ (NSString *)pp_deliveryAccessRequestUIDFromNotificationPayload:(NSDictionary *)payload
{
    NSDictionary *safePayload = [payload isKindOfClass:NSDictionary.class] ? payload : @{};
    if (PPAdminPayloadTargetsOtherApp(safePayload)) return @"";
    NSDictionary *meta = [safePayload[@"meta"] isKindOfClass:NSDictionary.class] ? safePayload[@"meta"] : @{};
    NSString *schema = PPAdminRouteTrimmedString(safePayload[@"schemaVersion"] ?: meta[@"schemaVersion"]);
    if (schema.length > 0 && !PPAdminPayloadHasSupportedSchema(safePayload)) return @"";
    NSString *route = PPAdminRouteTrimmedString(safePayload[@"route"] ?: meta[@"route"]).lowercaseString;
    NSString *eventType = PPAdminRouteTrimmedString(safePayload[@"eventType"] ?: meta[@"eventType"] ?: safePayload[@"notificationType"] ?: meta[@"notificationType"]).lowercaseString;
    NSString *contextType = PPAdminRouteTrimmedString(safePayload[@"contextType"] ?: meta[@"contextType"]).lowercaseString;
    BOOL isAccessReview = [route isEqualToString:@"admin_access_review"] ||
                          [eventType isEqualToString:@"staff.access.submitted"] ||
                          [contextType isEqualToString:@"pro_access_request"];
    if (!isAccessReview) return @"";
    NSString *requestUID = PPAdminRouteTrimmedString(safePayload[@"requestUid"] ?: meta[@"requestUid"] ?: safePayload[@"contextId"] ?: meta[@"contextId"]);
    if (requestUID.length == 0 || requestUID.length > 128 || [requestUID containsString:@"/"] ||
        [requestUID isEqualToString:@"."] || [requestUID isEqualToString:@".."]) {
        return @"";
    }
    return requestUID;
}

+ (NSString *)pp_supportThreadIDFromNotificationPayload:(NSDictionary *)payload
{
    NSDictionary *safePayload = [payload isKindOfClass:NSDictionary.class] ? payload : @{};
    if (PPAdminPayloadTargetsOtherApp(safePayload)) return @"";
    NSDictionary *meta = [safePayload[@"meta"] isKindOfClass:NSDictionary.class] ? safePayload[@"meta"] : @{};
    NSString *schema = PPAdminRouteTrimmedString(safePayload[@"schemaVersion"] ?: meta[@"schemaVersion"]);
    if (schema.length > 0 && !PPAdminPayloadHasSupportedSchema(safePayload)) return @"";
    NSString *route = PPAdminRouteTrimmedString(safePayload[@"route"] ?: meta[@"route"]).lowercaseString;
    NSString *contextType = PPAdminRouteTrimmedString(safePayload[@"contextType"] ?: meta[@"contextType"]).lowercaseString;
    NSString *eventType = PPAdminRouteTrimmedString(safePayload[@"eventType"] ?: meta[@"eventType"] ?: safePayload[@"type"] ?: meta[@"type"]).lowercaseString;
    NSString *scope = PPAdminRouteTrimmedString(safePayload[@"scope"] ?: meta[@"scope"]).lowercaseString;
    BOOL isOrderSupportRequest = [contextType isEqualToString:@"order_support_request"] ||
                                 [eventType isEqualToString:@"staff.support.order_request_created"] ||
                                 [route isEqualToString:@"payments_order"];
    if (isOrderSupportRequest) return @"";
    BOOL isSupportChat = [route isEqualToString:@"support"] ||
                         [route isEqualToString:@"support_chat"] ||
                         [route isEqualToString:@"chat"] ||
                         [contextType isEqualToString:@"support"] ||
                         [scope isEqualToString:@"staff.support"] ||
                         [eventType isEqualToString:@"staff.support.thread_created"] ||
                         [eventType isEqualToString:@"staff.support.message_created"] ||
                         [eventType isEqualToString:@"staff.chat.message"];
    if (!isSupportChat) return @"";
    NSString *threadID = PPAdminRouteTrimmedString(
        safePayload[@"threadId"] ?: meta[@"threadId"] ?:
        safePayload[@"conversationId"] ?: meta[@"conversationId"] ?:
        safePayload[@"contextId"] ?: meta[@"contextId"]
    );
    if (threadID.length == 0 || threadID.length > 200 || [threadID containsString:@"/"] ||
        [threadID isEqualToString:@"."] || [threadID isEqualToString:@".."]) {
        return @"";
    }
    return threadID;
}

extern BOOL PP_TouchDotsEnabled;

- (void)pp_storeFCMToken:(NSString *)token {
    NSString *safeToken = PPAdminRouteTrimmedString(token);
    if (safeToken.length == 0) {
        return;
    }

    self.fcmToken = safeToken;
    PPNotifications.deviceToken = safeToken;
}

- (void)pp_resolveCurrentFCMTokenWithCompletion:(void (^)(NSString * _Nullable token))completion {
    if ([PPLocalCreditEmulator isEnabled]) {
        if (completion) completion(nil);
        return;
    }
    // FCM must resolve the token only after the current APNs token is forwarded.
    // Never acknowledge a cached FCM token obtained before APNs registration.
    if (self.apnsTokenHexString.length == 0) {
        if (completion) completion(nil);
        return;
    }
    [[FIRMessaging messaging] tokenWithCompletion:^(NSString * _Nullable token, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *safeToken = error ? @"" : PPAdminRouteTrimmedString(token);
            if (safeToken.length > 0) {
                [self pp_storeFCMToken:safeToken];
            } else if (error) {
                NSLog(@"[FIRMessaging] Unable to resolve current FCM token: %@", error.localizedDescription);
            }
            if (completion) completion(safeToken.length > 0 ? safeToken : nil);
        });
    }];
}


- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    
    // PPImageCollectionRow auto-registers via +load — no manual registration needed.

    // Configure Firebase as early as possible for Messaging/Auth consumers.
    [AppMgr configureFirebase];
    
    // In AppDelegate.m - application:didFinishLaunchingWithOptions:
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"_UIConstraintBasedLayoutLogUnsatisfiable"];
    
    [self setupAppAppearance];          // keep your existing method
    NSString *lang = [Language currentLanguageCode];
    [Language userSelectedLanguage:lang];
    [PPNewOrderAlertRepeat setLanguageCode:lang];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [PPNewOrderAlertRepeat prewarmFallbackLoopedSoundInBundle:NSBundle.mainBundle];
    });
    
    [[NSUserDefaults standardUserDefaults] setObject:lang forKey:@"AppleLanguages"];
    [[NSUserDefaults standardUserDefaults] synchronize];

    PPAdminNotificationDelegate = self;
    FIRUser *currentAuthUser = [FIRAuth auth].currentUser;
    self.notificationSessionUID = currentAuthUser.uid;
    
    NSLog(@"\n"
          @"=========================================================================\n"
          @"🛡️  [PPADMIN APPDELEGATE] Application Launch & Backend Initialization\n"
          @"=========================================================================\n"
          @"   🔥 Firebase App  : %@\n"
          @"   👤 Auth Status   : %@\n"
          @"   🆔 Current UID   : %@\n"
          @"   📧 Auth Email    : %@\n"
          @"   🌐 Language      : %@ (%@)\n"
          @"   🔔 Push Channel  : Registering APNs & Notifications V2\n"
          @"   🚀 Launch Options: %@\n"
          @"=========================================================================",
          [FIRApp defaultApp] ? @"CONFIGURED & ACTIVE" : @"NOT INITIALIZED",
          currentAuthUser ? @"AUTHENTICATED (User Present)" : @"UNAUTHENTICATED (No User)",
          currentAuthUser.uid ?: @"(none)",
          currentAuthUser.email ?: @"(none)",
          lang ?: @"ar",
          [Language isRTL] ? @"RTL Arabic Primary" : @"LTR English Secondary",
          launchOptions ? [NSString stringWithFormat:@"%lu keys", (unsigned long)launchOptions.count] : @"Standard Launch"
    );

    // --- Push ---
    // Set the delegate before the single APNs registration below.
    [FIRMessaging messaging].delegate = self;
    [self pp_registerForAdminTokenSync];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pp_handleAdminApplicationDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pp_handleAdminApplicationDidLeaveForeground:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pp_handleAdminApplicationDidLeaveForeground:)
                                                 name:UIApplicationDidEnterBackgroundNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pp_handleAdminApplicationDidLeaveForeground:)
                                                 name:UIApplicationWillTerminateNotification
                                               object:nil];
    
    // Register for remote notifications
    [self registerForRemoteNotifications];

    // Reconcile pending in-flight Live Pet Return commands on launch
    [LivePetReturnRecoveryServiceBridge startAutoReconciliation];
    
    // ✅ iOS 12 fallback (no SceneDelegate)
    if (@available(iOS 13.0, *)) {
        // handled by SceneDelegate
    } else {
        self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        UIViewController *rootVC = PPAdminLegacyCompatibleLoginRootController();
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:rootVC];
        self.window.rootViewController = nav;
        [self.window makeKeyAndVisible];
    }
    
    return YES;
}


#pragma mark - UISceneSession lifecycle (iOS 13+)

- (UISceneConfiguration *)application:(UIApplication *)application
  configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                               options:(UISceneConnectionOptions *)options API_AVAILABLE(ios(13.0)) {
    UISceneConfiguration *config = [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                                                 sessionRole:connectingSceneSession.role];
    config.delegateClass = [SceneDelegate class];
    return config;
}

// ===============================  NOTIFICATIONS ===========================================================//



#pragma mark - Remote Notifications Registration

- (void)registerForRemoteNotifications {
    if ([PPLocalCreditEmulator isEnabled]) return; // APNs/FCM are outside the local fixture environment.
    if ([UNUserNotificationCenter class] != nil) {
        // iOS 10 or later
        UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
        center.delegate = self;
        [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge)
                              completionHandler:^(BOOL granted, NSError * _Nullable error) {
            if (error) {
                NSLog(@"Error requesting notification authorization: %@", error);
            }
        }];
    } else {
        // iOS 9 or earlier
        UIUserNotificationType allNotificationTypes = (UIUserNotificationTypeSound | UIUserNotificationTypeAlert | UIUserNotificationTypeBadge);
        UIUserNotificationSettings *settings = [UIUserNotificationSettings settingsForTypes:allNotificationTypes categories:nil];
        [[UIApplication sharedApplication] registerUserNotificationSettings:settings];
    }
    
    [[UIApplication sharedApplication] registerForRemoteNotifications];
}

#pragma mark - APNs Token Methods

// This method is called when APNs has assigned the device a unique token
- (void)application:(UIApplication *)application didRegisterForRemoteNotificationsWithDeviceToken:(NSData *)deviceToken {
    // Convert device token to string
    const char *data = [deviceToken bytes];
    NSMutableString *tokenString = [NSMutableString string];
    for (NSUInteger i = 0; i < [deviceToken length]; i++) {
        [tokenString appendFormat:@"%02.2hhX", data[i]];
    }
    
    self.apnsTokenHexString = [tokenString copy];
    NSLog(@"PPLAB NotificationsV2 admin APNS update | hasToken=%@",
          self.apnsTokenHexString.length > 0 ? @"yes" : @"no");
    
    // Forward APNs token to Firebase Auth for silent phone authentication verification
    [[FIRAuth auth] setAPNSToken:deviceToken type:FIRAuthAPNSTokenTypeUnknown];

    // Forward the token to Firebase Messaging
    [FIRMessaging messaging].APNSToken = deviceToken;
    self.notificationV2RegistrationNeedsForegroundRetry = YES;
    [self pp_attemptAdminNotificationV2RegistrationForReason:@"apns_registration"];
}

// This method is called if APNs registration fails
- (void)application:(UIApplication *)application didFailToRegisterForRemoteNotificationsWithError:(NSError *)error {
    self.apnsTokenHexString = nil;
    self.notificationV2RegistrationNeedsForegroundRetry = YES;
    NSLog(@"[FIRMessaging] Failed to register for remote notifications: %@", error.localizedDescription);
}

#pragma mark - Remote Notifications Handling (Silent Auth Push)

- (void)application:(UIApplication *)application
didReceiveRemoteNotification:(NSDictionary *)userInfo
fetchCompletionHandler:(void (^)(UIBackgroundFetchResult))completionHandler {
    if ([[FIRAuth auth] canHandleNotification:userInfo]) {
        completionHandler(UIBackgroundFetchResultNoData);
        return;
    }
    if ([AppDelegate pp_isNotificationPayloadRoutable:userInfo] && [PPNewOrderAlertRepeat isNewOrderPayload:userInfo]) {
        if (application.applicationState == UIApplicationStateActive) {
            [PPNewOrderAlertRepeat acknowledgeOpen];
            completionHandler(UIBackgroundFetchResultNoData);
            return;
        }
        [PPNewOrderAlertRepeat ensureScheduledFromAppBackgroundForPayload:userInfo
                                                                   bundle:NSBundle.mainBundle
                                                               completion:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completionHandler) completionHandler(UIBackgroundFetchResultNewData);
            });
        }];
        return;
    }
    completionHandler(UIBackgroundFetchResultNoData);
}

#pragma mark - URL Handling

- (BOOL)application:(UIApplication *)app
            openURL:(NSURL *)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {
    if (!url) {
        return NO;
    }
    if ([[FIRAuth auth] canHandleURL:url]) {
        return YES;
    }
    return [GIDSignIn.sharedInstance handleURL:url];
}

#pragma mark - FIRMessagingDelegate Methods

// This method is called whenever FCM receives a new registration token
- (void)messaging:(FIRMessaging *)messaging didReceiveRegistrationToken:(NSString *)fcmToken {
    (void)messaging;
    NSLog(@"PPLAB NotificationsV2 admin FCM update | hasToken=%@", fcmToken.length > 0 ? @"yes" : @"no");
    NSString *safeToken = PPAdminRouteTrimmedString(fcmToken);
    if (safeToken.length == 0) {
        return;
    }
    [self pp_storeFCMToken:safeToken];
    
    // Registration is server-authoritative through Notifications V2. Keep the
    // FCM token in process only; never mirror raw device tokens into UsersCol.
    [self sendTokenToServer:safeToken];
    [self pp_attemptAdminNotificationV2RegistrationForReason:@"fcm_refresh"];
    
    // Post notification that token has been updated
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FCMTokenUpdated" object:safeToken];
}

#pragma mark - Handle Token

- (void)pp_registerForAdminTokenSync {
    if ([PPLocalCreditEmulator isEnabled]) return;
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    BOOL soundAllowed = ![settings objectForKey:@"PPNotifSound_Enabled"] || [settings boolForKey:@"PPNotifSound_Enabled"];
    BOOL orderAllowed = ![settings objectForKey:@"PPNotifChannel_Order"] || [settings boolForKey:@"PPNotifChannel_Order"];
    [PPNewOrderAlertRepeat setSoundAndOrderAllowed:soundAllowed && orderAllowed];
    [self pp_syncCachedNotificationV2BindingToRepeatStateForUID:[FIRAuth auth].currentUser.uid];
    __weak typeof(self) weakSelf = self;
    [self pp_attemptAdminNotificationV2RegistrationForReason:@"launch_sync"];

    self.authStateHandle = [[FIRAuth auth] addAuthStateDidChangeListener:^(FIRAuth * _Nonnull auth, FIRUser * _Nullable user) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!strongSelf.notificationV2LogoutBarrierActive && strongSelf.notificationSessionUID.length &&
            ![strongSelf.notificationSessionUID isEqualToString:user.uid]) {
            strongSelf.notificationV2LifecycleEpoch += 1;
        }
        strongSelf.notificationSessionUID = user.uid;
        [PPNewOrderAlertRepeat reconcileAuthenticatedUID:user.uid];
        if (user.uid.length == 0 || strongSelf.notificationV2LogoutBarrierActive) return;
        [strongSelf pp_syncCachedNotificationV2BindingToRepeatStateForUID:user.uid];
        [strongSelf pp_attemptAdminNotificationV2RegistrationForReason:@"auth_change"];
    }];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pp_adminSessionDidBecomeAvailable:)
                                                 name:UserManagerAuthStateDidChangeNotification
                                               object:nil];
}

- (void)pp_adminSessionDidBecomeAvailable:(NSNotification *)notification
{
    (void)notification;
    [self pp_attemptAdminNotificationV2RegistrationForReason:@"staff_session_ready"];
}

- (BOOL)pp_hasCurrentAdminNotificationV2BindingForUID:(NSString *)uid
{
    NSString *safeUID = PPAdminRouteTrimmedString(uid);
    NSDictionary *binding = [NSUserDefaults.standardUserDefaults dictionaryForKey:PPAdminNotificationV2BindingDefaultsKey];
    if (![binding isKindOfClass:NSDictionary.class] || safeUID.length == 0) {
        return NO;
    }

    NSString *bindingUID = PPAdminRouteTrimmedString(binding[@"uid"]);
    NSString *installationId = PPAdminRouteTrimmedString(binding[@"installationId"]);
    NSString *appId = PPAdminRouteTrimmedString(binding[@"appId"]);
    NSString *environment = PPAdminRouteTrimmedString(binding[@"environment"]);
    NSString *bindingGeneration = PPAdminRouteTrimmedString(binding[@"bindingGeneration"]);
    NSString *fcmTokenHash = PPAdminRouteTrimmedString(binding[@"fcmTokenHash"]);
    NSNumber *leaseExpiresAtMillis = [binding[@"leaseExpiresAtMillis"] isKindOfClass:NSNumber.class]
        ? binding[@"leaseExpiresAtMillis"]
        : nil;
    NSTimeInterval refreshThresholdMillis = NSDate.date.timeIntervalSince1970 * 1000.0 +
        PPAdminNotificationLeaseRefreshLeadTimeMillis;
    BOOL leaseIsFresh = leaseExpiresAtMillis && leaseExpiresAtMillis.doubleValue > refreshThresholdMillis;
    return [bindingUID isEqualToString:safeUID] &&
        [appId isEqualToString:PPAdminNotificationV2AppID] &&
        [environment isEqualToString:PPAdminNotificationEnvironment()] &&
        installationId.length > 0 && bindingGeneration.length > 0 &&
        self.apnsTokenHexString.length > 0 &&
        fcmTokenHash.length > 0 &&
        [fcmTokenHash isEqualToString:PPAdminFCMTokenHash(self.fcmToken)] && leaseIsFresh;
}

- (void)pp_syncCachedNotificationV2BindingToRepeatStateForUID:(NSString *)uid
{
    NSString *safeUID = PPAdminRouteTrimmedString(uid);
    if (safeUID.length == 0) return;
    NSDictionary *binding = [NSUserDefaults.standardUserDefaults dictionaryForKey:PPAdminNotificationV2BindingDefaultsKey];
    if (![binding isKindOfClass:NSDictionary.class]) return;
    NSString *bindingUID = PPAdminRouteTrimmedString(binding[@"uid"]);
    NSString *appId = PPAdminRouteTrimmedString(binding[@"appId"]);
    NSNumber *leaseExpiresAtMillis = [binding[@"leaseExpiresAtMillis"] isKindOfClass:NSNumber.class]
        ? binding[@"leaseExpiresAtMillis"]
        : nil;
    if ([bindingUID isEqualToString:safeUID] &&
        [appId isEqualToString:PPAdminNotificationV2AppID] &&
        leaseExpiresAtMillis.doubleValue > NSDate.date.timeIntervalSince1970 * 1000.0) {
        [PPNewOrderAlertRepeat updateBindingForUID:safeUID leaseExpiresAtMillis:leaseExpiresAtMillis.doubleValue];
    }
}

- (void)pp_handleAdminApplicationDidLeaveForeground:(NSNotification *)notification
{
    (void)notification;
    [PPNewOrderAlertRepeat setAppInForeground:NO];
}

- (void)pp_handleAdminApplicationDidBecomeActive:(NSNotification *)notification
{
    (void)notification;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_handleAdminApplicationDidBecomeActive:nil];
        });
        return;
    }
    [PPNewOrderAlertRepeat acknowledgeOpen];
    [PPNewOrderAlertRepeat setLanguageCode:[Language currentLanguageCode]];
    if (self.notificationV2LogoutBarrierActive) {
        return;
    }

    // Reconcile pending in-flight Live Pet Return commands on app foreground
    [LivePetReturnRecoveryServiceBridge startAutoReconciliation];

    NSString *uid = PPAdminRouteTrimmedString([FIRAuth auth].currentUser.uid);
    if (uid.length == 0) {
        return;
    }
    [self pp_syncCachedNotificationV2BindingToRepeatStateForUID:uid];
    if (self.apnsTokenHexString.length == 0) {
        self.notificationV2RegistrationNeedsForegroundRetry = YES;
        if (![PPLocalCreditEmulator isEnabled]) [UIApplication.sharedApplication registerForRemoteNotifications];
        return;
    }
    NSTimeInterval sinceRenewal = NSDate.date.timeIntervalSince1970 - self.notificationV2LastRenewalAt;
    if (!self.notificationV2RegistrationNeedsForegroundRetry &&
        [self pp_hasCurrentAdminNotificationV2BindingForUID:uid] &&
        sinceRenewal >= 0 && sinceRenewal < PPAdminNotificationBindingRecheckSeconds) {
        return;
    }

    [self pp_attemptAdminNotificationV2RegistrationForReason:@"foreground_retry"];
}

- (void)sendTokenToServer:(NSString *)token {
    // Kept as a compatibility seam for the existing Firebase delegate call.
    // The token is consumed only by the V2 registration callable below.
    [self pp_storeFCMToken:token];
}

- (void)pp_beginNotificationV2LogoutBarrierWithCompletion:(dispatch_block_t)completion
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_beginNotificationV2LogoutBarrierWithCompletion:completion];
        });
        return;
    }

    if (!self.notificationV2LogoutBarrierActive) {
        [PPNewOrderAlertRepeat reconcileAuthenticatedUID:nil];
        self.notificationV2LogoutBarrierActive = YES;
        self.notificationV2LifecycleEpoch += 1;
        self.notificationV2PendingReason = nil;
        NSLog(@"PPLAB NotificationsV2 admin logout barrier raised | appId=%@ epoch=%lu inFlight=%@",
              PPAdminNotificationV2AppID,
              (unsigned long)self.notificationV2LifecycleEpoch,
              self.notificationV2RegistrationInFlight ? @"yes" : @"no");

    }

    if (completion) {
        if (!self.notificationV2LogoutBarrierWaiters) {
            self.notificationV2LogoutBarrierWaiters = [NSMutableArray array];
        }
        [self.notificationV2LogoutBarrierWaiters addObject:[completion copy]];
    }

    NSUInteger barrierEpoch = self.notificationV2LifecycleEpoch;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.notificationV2LogoutBarrierActive ||
            strongSelf.notificationV2LifecycleEpoch != barrierEpoch ||
            strongSelf.notificationV2LogoutBarrierWaiters.count == 0) {
            return;
        }
        NSLog(@"PPLAB NotificationsV2 admin logout barrier timeout | appId=%@ epoch=%lu inFlight=%@ continuing=yes",
              PPAdminNotificationV2AppID,
              (unsigned long)barrierEpoch,
              strongSelf.notificationV2RegistrationInFlight ? @"yes" : @"no");
        [strongSelf pp_releaseNotificationV2LogoutBarrierWaiters];
    });

    if (!self.notificationV2RegistrationInFlight) {
        [self pp_releaseNotificationV2LogoutBarrierWaiters];
    }
}

- (void)pp_releaseNotificationV2LogoutBarrierWaiters
{
    NSArray *waiters = [self.notificationV2LogoutBarrierWaiters copy] ?: @[];
    [self.notificationV2LogoutBarrierWaiters removeAllObjects];
    for (id waiterObject in waiters) {
        dispatch_block_t waiter = (dispatch_block_t)waiterObject;
        waiter();
    }
}

- (void)pp_endNotificationV2LogoutBarrier
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_endNotificationV2LogoutBarrier];
        });
        return;
    }

    self.notificationV2LogoutBarrierActive = NO;
    self.notificationV2PendingReason = nil;
    [self.notificationV2LogoutBarrierWaiters removeAllObjects];
    NSLog(@"PPLAB NotificationsV2 admin logout barrier lowered | appId=%@ epoch=%lu",
          PPAdminNotificationV2AppID,
          (unsigned long)self.notificationV2LifecycleEpoch);
}

- (void)pp_abortNotificationV2LogoutBarrierAndRefreshForReason:(NSString *)reason
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_abortNotificationV2LogoutBarrierAndRefreshForReason:reason];
        });
        return;
    }

    [self pp_endNotificationV2LogoutBarrier];
    NSString *safeReason = PPAdminRouteTrimmedString(reason);
    [self pp_attemptAdminNotificationV2RegistrationForReason:safeReason.length > 0 ? safeReason : @"logout_aborted"];
}

- (BOOL)pp_adminNotificationV2RegistrationIsCurrentForUID:(NSString *)uid epoch:(NSUInteger)epoch
{
    NSString *activeUID = PPAdminRouteTrimmedString([FIRAuth auth].currentUser.uid);
    NSString *activeModelUID = PPAdminRouteTrimmedString(UsrMgr.currentUser.uid.length > 0 ? UsrMgr.currentUser.uid : UsrMgr.currentUser.ID);
    NSString *safeUID = PPAdminRouteTrimmedString(uid);
    return !self.notificationV2LogoutBarrierActive &&
        epoch == self.notificationV2LifecycleEpoch &&
        [activeUID isEqualToString:safeUID] &&
        [activeModelUID isEqualToString:safeUID];
}

- (void)pp_compensateStaleAdminNotificationV2Registration:(NSDictionary *)response
                                                       uid:(NSString *)uid
                                            installationId:(NSString *)installationId
                                                environment:(NSString *)environment
                                                 completion:(dispatch_block_t)completion
{
    dispatch_block_t finish = completion ?: ^{};
    BOOL ok = [response[@"ok"] respondsToSelector:@selector(boolValue)] && [response[@"ok"] boolValue];
    NSString *bindingGeneration = PPAdminRouteTrimmedString(response[@"bindingGeneration"]);
    NSString *fcmTokenHash = PPAdminRouteTrimmedString(response[@"fcmTokenHash"]);
    NSString *activeUID = PPAdminRouteTrimmedString([FIRAuth auth].currentUser.uid);
    if (!ok || ![activeUID isEqualToString:PPAdminRouteTrimmedString(uid)] ||
        PPAdminRouteTrimmedString(installationId).length == 0 ||
        bindingGeneration.length == 0 || fcmTokenHash.length == 0) {
        NSLog(@"PPLAB NotificationsV2 admin stale registration discarded | appId=%@ compensated=no hasAuth=%@ hasBinding=%@",
              PPAdminNotificationV2AppID,
              [activeUID isEqualToString:PPAdminRouteTrimmedString(uid)] ? @"yes" : @"no",
              bindingGeneration.length > 0 && fcmTokenHash.length > 0 ? @"yes" : @"no");
        finish();
        return;
    }

    NSDictionary *payload = @{
        @"installationId": PPAdminRouteTrimmedString(installationId),
        @"reason": @"logout",
        @"appId": PPAdminNotificationV2AppID,
        @"environment": PPAdminRouteTrimmedString(environment).length > 0 ? PPAdminRouteTrimmedString(environment) : PPAdminNotificationEnvironment(),
        @"bindingGeneration": bindingGeneration,
        @"expectedFcmTokenHash": fcmTokenHash
    };
    FIRHTTPSCallable *callable = [[FIRFunctions functionsForRegion:@"us-central1"] HTTPSCallableWithName:@"deactivateNotificationDeviceV2"];
    callable.timeoutInterval = 10.0;
    [callable callWithObject:payload completion:^(FIRHTTPSCallableResult * _Nullable result, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSDictionary *deactivateResponse = [result.data isKindOfClass:NSDictionary.class] ? result.data : @{};
            BOOL deactivateOK = [deactivateResponse[@"ok"] respondsToSelector:@selector(boolValue)] && [deactivateResponse[@"ok"] boolValue];
            NSLog(@"PPLAB NotificationsV2 admin stale registration compensated | appId=%@ ok=%@ error=%@",
                  PPAdminNotificationV2AppID,
                  deactivateOK ? @"yes" : @"no",
                  error.localizedDescription ?: @"none");
            finish();
        });
    }];
}

- (void)pp_attemptAdminNotificationV2RegistrationForReason:(NSString *)reason
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_attemptAdminNotificationV2RegistrationForReason:reason];
        });
        return;
    }

    NSString *safeReason = PPAdminRouteTrimmedString(reason);
    if ([PPLocalCreditEmulator isEnabled]) return;
    if (self.notificationV2LogoutBarrierActive) {
        NSLog(@"PPLAB NotificationsV2 admin registration blocked | reason=%@ appId=%@ logoutBarrier=yes epoch=%lu",
              safeReason.length > 0 ? safeReason : @"unknown",
              PPAdminNotificationV2AppID,
              (unsigned long)self.notificationV2LifecycleEpoch);
        return;
    }

    NSString *uid = PPAdminRouteTrimmedString([FIRAuth auth].currentUser.uid);
    NSString *modelUID = PPAdminRouteTrimmedString(UsrMgr.currentUser.uid.length > 0 ? UsrMgr.currentUser.uid : UsrMgr.currentUser.ID);
    if (uid.length == 0 || ![modelUID isEqualToString:uid]) {
        NSLog(@"PPLAB NotificationsV2 admin registration skipped | reason=%@ canonical_session=no appId=%@",
              safeReason.length > 0 ? safeReason : @"unknown",
              PPAdminNotificationV2AppID);
        return;
    }

    // The APNs callback wakes this path once the transport identity is ready.
    self.notificationV2RegistrationNeedsForegroundRetry = YES;
    if (self.apnsTokenHexString.length == 0) return;

    if (self.notificationV2RegistrationInFlight) {
        self.notificationV2PendingReason = safeReason.length > 0 ? safeReason : @"coalesced";
        NSLog(@"PPLAB NotificationsV2 admin registration coalesced | reason=%@ appId=%@",
              self.notificationV2PendingReason,
              PPAdminNotificationV2AppID);
        return;
    }
    NSUInteger registrationEpoch = self.notificationV2LifecycleEpoch;
    self.notificationV2RegistrationInFlight = YES;

    __weak typeof(self) weakSelf = self;
    [AppMgr checkIfAdmin:^(BOOL isAdmin) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;

            if (!isAdmin || ![strongSelf pp_adminNotificationV2RegistrationIsCurrentForUID:uid epoch:registrationEpoch]) {
                NSLog(@"PPLAB NotificationsV2 admin registration skipped | reason=%@ authorized_staff=no appId=%@",
                      safeReason.length > 0 ? safeReason : @"unknown",
                      PPAdminNotificationV2AppID);
                [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                return;
            }

            PPStaffDoc *staffSession = [PPStaffAuth shared].cachedCurrentStaff;
            BOOL hasNotificationsView = [staffSession hasPermission:kStaffPermNotificationsView];
            if (!hasNotificationsView) {
                NSLog(@"PPLAB NotificationsV2 admin registration skipped | reason=%@ scope_permissions=no appId=%@",
                      safeReason.length > 0 ? safeReason : @"unknown",
                      PPAdminNotificationV2AppID);
                [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                return;
            }

            [strongSelf pp_resolveCurrentFCMTokenWithCompletion:^(NSString * _Nullable token) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;

                NSString *safeToken = PPAdminRouteTrimmedString(token);
                BOOL registrationIsCurrent = [strongSelf pp_adminNotificationV2RegistrationIsCurrentForUID:uid epoch:registrationEpoch];
                if (!registrationIsCurrent || safeToken.length == 0) {
                    NSLog(@"PPLAB NotificationsV2 admin registration skipped | reason=%@ auth_changed_or_stale=%@ hasFCM=%@ appId=%@",
                          safeReason.length > 0 ? safeReason : @"unknown",
                          registrationIsCurrent ? @"no" : @"yes",
                          safeToken.length > 0 ? @"yes" : @"no",
                          PPAdminNotificationV2AppID);
                    [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                    return;
                }

                [PPFIRInstallation installationIDWithCompletion:^(NSString * _Nullable installationId, NSError * _Nullable installationError) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) strongSelf = weakSelf;
                        if (!strongSelf) return;

                        NSString *safeInstallationId = PPAdminRouteTrimmedString(installationId);
                        BOOL registrationIsCurrent = [strongSelf pp_adminNotificationV2RegistrationIsCurrentForUID:uid epoch:registrationEpoch];
                        if (!registrationIsCurrent || safeInstallationId.length == 0) {
                            NSLog(@"PPLAB NotificationsV2 admin registration skipped | reason=%@ auth_changed_or_stale=%@ hasInstallation=%@ appId=%@ error=%@",
                                  safeReason.length > 0 ? safeReason : @"unknown",
                                  registrationIsCurrent ? @"no" : @"yes",
                                  safeInstallationId.length > 0 ? @"yes" : @"no",
                                  PPAdminNotificationV2AppID,
                                  installationError.localizedDescription ?: @"none");
                            [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                            return;
                        }

                        NSMutableArray<NSString *> *notificationScopes = [NSMutableArray array];
                        BOOL hasPayments = [staffSession hasPermission:kStaffPermPaymentsView] ||
                            [staffSession hasPermission:kStaffPermPaymentsManage] ||
                            [staffSession hasPermission:kStaffPermPaymentsRefund];
                        BOOL hasSupport = [staffSession hasPermission:kStaffPermSupportView] ||
                            [staffSession hasPermission:kStaffPermSupportManage];
                        BOOL hasModeration = [staffSession hasPermission:kStaffPermModerationView] ||
                            [staffSession hasPermission:kStaffPermModerationManage] ||
                            [staffSession hasPermission:@"providers.view"] ||
                            [staffSession hasPermission:@"providers.manage"];
                        if (hasPayments) {
                            [notificationScopes addObjectsFromArray:@[@"staff.orders", @"staff.payments", @"staff.delivery"]];
                        }
                        if (!hasPayments && [staffSession hasAnyPermission:@[@"delivery.tasks.manage", @"delivery.view", @"delivery.dispatch"]]) {
                            [notificationScopes addObject:@"staff.delivery"];
                        }
                        if (hasSupport) [notificationScopes addObject:@"staff.support"];
                        if ([[PPServiceManager sharedManager] currentAdminCanReceiveServiceNotifications]) {
                            [notificationScopes addObject:@"staff.services"];
                        }
                        if (hasModeration) [notificationScopes addObject:@"staff.moderation"];
                        if ([staffSession hasGlobalScope] && [staffSession hasAnyPermission:@[
                            @"providers.manage", @"community.organization.verify",
                            @"community.organization.suspend", @"community.moderation.resolve"
                        ]]) [notificationScopes addObject:@"staff.community"];
                        if ([staffSession hasPermission:kStaffPermNotificationsSend]) [notificationScopes addObject:@"staff.manual"];
                        BOOL isSuperAdminReviewer = [staffSession.roleIdentifier isEqualToString:@"super_admin"] &&
                            [staffSession hasPermission:@"iam.staff.create"];
                        BOOL isOfficialOwnerReviewer = [uid isEqualToString:@"PUIDPOFFICILAL20262214"] &&
                            [staffSession.roleIdentifier isEqualToString:@"owner"] &&
                            [staffSession hasGlobalScope] &&
                            [staffSession hasPermission:@"providers.manage"] &&
                            [staffSession hasPermission:@"delivery.driver.manage"];
                        if (isSuperAdminReviewer || isOfficialOwnerReviewer) [notificationScopes addObject:@"staff.access"];
                        if (notificationScopes.count == 0) {
                            NSLog(@"PPLAB NotificationsV2 admin registration skipped | reason=scope_permissions_no_v2_scope appId=%@", PPAdminNotificationV2AppID);
                            [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                            return;
                        }
                        NSMutableDictionary *payload = [@{
                            @"installationId": safeInstallationId,
                            @"platform": @"ios",
                            @"appId": @"admin_ios",
                            @"bundleId": PPAdminRouteTrimmedString(NSBundle.mainBundle.bundleIdentifier),
                            @"environment": PPAdminNotificationEnvironment(),
                            @"fcmToken": safeToken,
                            @"notificationScopes": notificationScopes,
                            @"providerIds": @[],
                            @"capabilities": @{
                                @"customer": @NO,
                                @"provider": @NO,
                                @"staff": @YES
                            },
                            @"locale": PPAdminRouteTrimmedString([Language currentLanguageCode]),
                            @"timezone": PPAdminRouteTrimmedString(NSTimeZone.localTimeZone.name),
                            @"appVersion": PPAdminRouteTrimmedString(AppMgr.appVersion),
                            @"osVersion": PPAdminRouteTrimmedString(UIDevice.currentDevice.systemVersion),
                            @"deviceModel": PPAdminCurrentDeviceModel()
                        } mutableCopy];
                        NSString *apnsTokenHash = PPAdminRouteTrimmedString(strongSelf.apnsTokenHexString);
                        if (apnsTokenHash.length > 0) payload[@"apnsTokenHash"] = apnsTokenHash;

                        FIRHTTPSCallable *callable = [[FIRFunctions functionsForRegion:@"us-central1"] HTTPSCallableWithName:@"registerNotificationDeviceV2"];
                        callable.timeoutInterval = 30.0;
                        NSLog(@"PPLAB NotificationsV2 admin registration start | reason=%@ appId=%@ scopes=%lu",
                              safeReason.length > 0 ? safeReason : @"unknown",
                              PPAdminNotificationV2AppID,
                              (unsigned long)notificationScopes.count);

                        [callable callWithObject:payload completion:^(FIRHTTPSCallableResult * _Nullable result, NSError * _Nullable error) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                __strong typeof(weakSelf) strongSelf = weakSelf;
                                if (!strongSelf) return;

                                if (error) {
                                    strongSelf.notificationV2RegistrationNeedsForegroundRetry = YES;
                                    NSLog(@"PPLAB NotificationsV2 admin registration failed | reason=%@ appId=%@ error=%@",
                                          safeReason.length > 0 ? safeReason : @"unknown",
                                          PPAdminNotificationV2AppID,
                                          error.localizedDescription ?: @"unknown");
                                    [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                                    return;
                                }

                                NSDictionary *response = [result.data isKindOfClass:NSDictionary.class] ? result.data : @{};
                                if (![strongSelf pp_adminNotificationV2RegistrationIsCurrentForUID:uid epoch:registrationEpoch]) {
                                    NSLog(@"PPLAB NotificationsV2 admin registration ignored | reason=%@ appId=%@ auth_changed_or_stale=yes",
                                          safeReason.length > 0 ? safeReason : @"unknown",
                                          PPAdminNotificationV2AppID);
                                    [strongSelf pp_compensateStaleAdminNotificationV2Registration:response
                                                                                          uid:uid
                                                                               installationId:safeInstallationId
                                                                                   environment:PPAdminNotificationEnvironment()
                                                                                    completion:^{
                                        [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                                    }];
                                    return;
                                }

                                BOOL ok = [response[@"ok"] respondsToSelector:@selector(boolValue)] && [response[@"ok"] boolValue];
                                NSString *bindingGeneration = PPAdminRouteTrimmedString(response[@"bindingGeneration"]);
                                NSString *fcmTokenHash = PPAdminRouteTrimmedString(response[@"fcmTokenHash"]);
                                NSString *environment = PPAdminRouteTrimmedString(response[@"environment"]);
                                NSNumber *leaseExpiresAtMillis = [response[@"leaseExpiresAtMillis"] isKindOfClass:NSNumber.class]
                                    ? response[@"leaseExpiresAtMillis"]
                                    : nil;
                                BOOL storedCurrentBinding = NO;
                                NSString *requestedTokenHash = PPAdminFCMTokenHash(safeToken);
                                BOOL matchesRequest = [PPAdminRouteTrimmedString(response[@"uid"]) isEqualToString:uid] &&
                                    [PPAdminRouteTrimmedString(response[@"installationId"]) isEqualToString:safeInstallationId] &&
                                    [PPAdminRouteTrimmedString(response[@"appId"]) isEqualToString:PPAdminNotificationV2AppID] &&
                                    [environment isEqualToString:PPAdminNotificationEnvironment()] &&
                                    [fcmTokenHash isEqualToString:requestedTokenHash] &&
                                    [requestedTokenHash isEqualToString:PPAdminFCMTokenHash(strongSelf.fcmToken)] &&
                                    [response[@"isActive"] respondsToSelector:@selector(boolValue)] && [response[@"isActive"] boolValue] &&
                                    leaseExpiresAtMillis.doubleValue > NSDate.date.timeIntervalSince1970 * 1000.0 &&
                                    strongSelf.apnsTokenHexString.length > 0;
                                if (ok && matchesRequest && bindingGeneration.length > 0 && fcmTokenHash.length > 0) {
                                    NSMutableDictionary *binding = [@{
                                        @"uid": uid,
                                        @"installationId": safeInstallationId,
                                        @"appId": PPAdminNotificationV2AppID,
                                        @"environment": environment,
                                        @"bindingGeneration": bindingGeneration,
                                        @"fcmTokenHash": fcmTokenHash
                                    } mutableCopy];
                                    if (leaseExpiresAtMillis.doubleValue > 0) {
                                        binding[@"leaseExpiresAtMillis"] = leaseExpiresAtMillis;
                                    }
                                    [NSUserDefaults.standardUserDefaults setObject:binding forKey:PPAdminNotificationV2BindingDefaultsKey];
                                    [PPNewOrderAlertRepeat updateBindingForUID:uid leaseExpiresAtMillis:leaseExpiresAtMillis.doubleValue];
                                    storedCurrentBinding = YES;
                                    strongSelf.notificationV2LastRenewalAt = NSDate.date.timeIntervalSince1970;
                                }
                                strongSelf.notificationV2RegistrationNeedsForegroundRetry = !storedCurrentBinding;
                                NSLog(@"PPLAB NotificationsV2 admin registration finish | reason=%@ appId=%@ ok=%@ hasBinding=%@",
                                      safeReason.length > 0 ? safeReason : @"unknown",
                                      PPAdminNotificationV2AppID,
                                      storedCurrentBinding ? @"yes" : @"no",
                                      storedCurrentBinding ? @"yes" : @"no");
                                [strongSelf pp_finishAdminNotificationV2RegistrationCycle];
                            });
                        }];
                    });
                }];
            }];
        });
    }];
}

- (void)pp_finishAdminNotificationV2RegistrationCycle
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_finishAdminNotificationV2RegistrationCycle];
        });
        return;
    }

    self.notificationV2RegistrationInFlight = NO;
    if (self.notificationV2LogoutBarrierActive) {
        self.notificationV2PendingReason = nil;
        [self pp_releaseNotificationV2LogoutBarrierWaiters];
        return;
    }

    NSString *pendingReason = PPAdminRouteTrimmedString(self.notificationV2PendingReason);
    self.notificationV2PendingReason = nil;
    if (pendingReason.length > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pp_attemptAdminNotificationV2RegistrationForReason:pendingReason];
        });
    }
}

#pragma mark - Get Current Token

// Method to get current FCM token
- (NSString *)getCurrentFCMToken {
    return self.fcmToken ?: @"";
}

// Method to check if token is available
- (BOOL)isFCMTokenAvailable {
    return self.fcmToken != nil && self.fcmToken.length > 0;
}

#pragma mark - UNUserNotificationCenterDelegate

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions options))completionHandler {
    (void)center;
    NSDictionary *payload = notification.request.content.userInfo;
    if (![AppDelegate pp_isNotificationPayloadRoutable:payload]) {
        completionHandler(UNNotificationPresentationOptionNone);
        return;
    }
    if ([PPNewOrderAlertRepeat isReminderRequest:notification.request]) {
        if ([PPNewOrderAlertRepeat isCurrentReminderRequest:notification.request]) [PPNewOrderAlertRepeat acknowledgeOpen];
        completionHandler(UNNotificationPresentationOptionNone);
        return;
    }
    if ([AppDelegate pp_subscriptionProfileFromNotificationPayload:payload].length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:@"PPProviderSubscriptionChanged" object:nil];
        });
    }
    BOOL isNewOrder = [PPNewOrderAlertRepeat isNewOrderPayload:payload];
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    BOOL soundAllowed = ![settings objectForKey:@"PPNotifSound_Enabled"] || [settings boolForKey:@"PPNotifSound_Enabled"];
    if (isNewOrder && [settings objectForKey:@"PPNotifChannel_Order"] && ![settings boolForKey:@"PPNotifChannel_Order"]) {
        completionHandler(UNNotificationPresentationOptionNone);
        return;
    }
    if (isNewOrder) [PPNewOrderAlertRepeat acknowledgeOpen];
    if (PPDriverTaskRoute(payload).count) [[NSNotificationCenter defaultCenter] postNotificationName:PPDriverTasksDidChangeNotification object:nil];
    BOOL loopedInForeground = isNewOrder && [payload[@"pp_looped_sound"] boolValue];
    if (loopedInForeground && soundAllowed) {
        [PPNewOrderAlertRepeat playSingleFallbackAlertSoundInBundle:NSBundle.mainBundle];
    }
    if (@available(iOS 14.0, *)) {
        UNNotificationPresentationOptions options = UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList;
        if (!loopedInForeground && soundAllowed) options |= UNNotificationPresentationOptionSound;
        completionHandler(options);
        return;
    }
    UNNotificationPresentationOptions legacyOptions = UNNotificationPresentationOptionAlert;
    if (!loopedInForeground && soundAllowed) legacyOptions |= UNNotificationPresentationOptionSound;
    completionHandler(legacyOptions);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))completionHandler {
    (void)center;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self userNotificationCenter:center didReceiveNotificationResponse:response withCompletionHandler:completionHandler];
        });
        return;
    }
    NSDictionary *payload = response.notification.request.content.userInfo;
    PPAdminNotificationContext *context = [AppDelegate pp_notificationContextForResponse:response];
    if (!context) {
        if (completionHandler) completionHandler();
        return;
    }
    if ([PPNewOrderAlertRepeat isReminderRequest:response.notification.request] && context.isCurrent) {
        [PPNewOrderAlertRepeat acknowledgeOpen];
    }
    if (context.moderationReportRef.length) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToModerationReportNotification object:context];
        if (completionHandler) completionHandler();
        return;
    }
    if (context.adoptionCaseType.length) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToAdoptionCaseNotification object:context];
        if (completionHandler) completionHandler();
        return;
    }
    if (context.isServiceRequest) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToServiceRequestNotification object:context];
        if (completionHandler) completionHandler();
        return;
    }
    if (context.isOrderSupport) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToOrderSupportRequestNotification
                                                            object:context];
        if (completionHandler) completionHandler();
        return;
    }
    NSString *profileID = [AppDelegate pp_subscriptionProfileFromNotificationPayload:payload];
    if (profileID.length) {
        [NSNotificationCenter.defaultCenter postNotificationName:PPAdminRouteToProviderApplicationNotification
                                                          object:context userInfo:@{@"subscriptionProfile": profileID}];
        if (completionHandler) completionHandler();
        return;
    }
    NSString *partnerApplicationID = [AppDelegate pp_partnerApplicationIDFromNotificationPayload:payload];
    if (partnerApplicationID.length > 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToProviderApplicationNotification
                                                            object:context
                                                          userInfo:@{@"applicationId": partnerApplicationID}];
        if (completionHandler) completionHandler();
        return;
    }
    NSString *accessRequestUID = [AppDelegate pp_deliveryAccessRequestUIDFromNotificationPayload:payload];
    if (accessRequestUID.length > 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToDeliveryAccessRequestNotification
                                                            object:context
                                                          userInfo:@{@"requestUid": accessRequestUID}];
        if (completionHandler) completionHandler();
        return;
    }
    NSString *supportThreadID = [AppDelegate pp_supportThreadIDFromNotificationPayload:payload];
    if (supportThreadID.length > 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToSupportThreadNotification
                                                            object:context
                                                          userInfo:@{@"threadId": supportThreadID}];
        if (completionHandler) completionHandler();
        return;
    }
    NSDictionary *driverRoute = PPDriverTaskRoute(payload);
    if (driverRoute.count) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToDriverTaskNotification object:context userInfo:driverRoute];
        if (completionHandler) completionHandler();
        return;
    }
    NSString *orderID = PPAdminPaymentOrderIDFromRemoteNotification(payload);
    if (orderID.length > 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PPAdminRouteToPaymentOrderNotification
                                                            object:context
                                                          userInfo:@{ PPAdminRouteToPaymentOrderIDUserInfoKey: orderID }];
    }
    if (completionHandler) completionHandler();
}





// =======================================================================================================================================================================/

- (void)setupAppAppearance {
    NSLog(@"[AppDelegate] setupAppAppearance called");
    
    NSString *savedTheme = [[NSUserDefaults standardUserDefaults] stringForKey:@"themePreference"];
    NSLog(@"[AppDelegate] savedTheme = %@", savedTheme);

    if (@available(iOS 13.0, *)) {
        if ([savedTheme isEqualToString:@"dark"]) {
            NSLog(@"[AppDelegate] Applying dark theme");
            self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        } else {
            NSLog(@"[AppDelegate] Applying light theme");
            self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        }
    }
    
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithTransparentBackground];
        appearance.backgroundColor = UIColor.clearColor;
        appearance.shadowColor = UIColor.clearColor;
        appearance.shadowImage = [[UIImage alloc] init];
        
        UIFont *titleFont = [UIFont fontWithName:@"Beiruti-Bold" size:18.0] ?: [UIFont boldSystemFontOfSize:18.0];
        UIFont *largeFont = [UIFont fontWithName:@"Beiruti-Bold" size:28.0] ?: [UIFont boldSystemFontOfSize:28.0];
        UIColor *titleColor = [UIColor colorNamed:@"TextPrimary"] ?: [UIColor labelColor];
        appearance.titleTextAttributes = @{
            NSFontAttributeName: [UIFontMetrics.defaultMetrics scaledFontForFont:titleFont],
            NSForegroundColorAttributeName: titleColor
        };
        appearance.largeTitleTextAttributes = @{
            NSFontAttributeName: [UIFontMetrics.defaultMetrics scaledFontForFont:largeFont],
            NSForegroundColorAttributeName: titleColor
        };
        
        [UINavigationBar appearance].standardAppearance = appearance;
        [UINavigationBar appearance].scrollEdgeAppearance = appearance;
        [UINavigationBar appearance].compactAppearance = appearance;
    }

}


#pragma mark - UISceneSession lifecycle



- (void)application:(UIApplication *)application didDiscardSceneSessions:(NSSet<UISceneSession *> *)sceneSessions {
    // Called when the user discards a scene session.
    // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
    // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
}


@end
