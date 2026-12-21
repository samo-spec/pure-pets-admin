#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>

NS_ASSUME_NONNULL_BEGIN

/// Device-local new-order repeating alert state, looped notification audio cache,
/// and notification-center scheduling shared by the Admin app and its notification extension.
@interface PPNewOrderAlertRepeat : NSObject

+ (BOOL)readEnabled NS_SWIFT_NAME(readEnabled());
+ (void)setRepeatEnabled:(BOOL)enabled NS_SWIFT_NAME(setRepeatEnabled(_:));
+ (void)setSoundAndOrderAllowed:(BOOL)allowed NS_SWIFT_NAME(setSoundAndOrderAllowed(_:));
+ (void)setLanguageCode:(nullable NSString *)languageCode;

+ (BOOL)isAppInForeground;
+ (void)setAppInForeground:(BOOL)foreground;

/// Marks the app as opened by the user: rotates the repeat epoch and immediately
/// cancels pending repeat alerts and removes delivered new-order/reminder notifications
/// so any in-progress alert audio stops immediately.
+ (void)acknowledgeOpen;

+ (void)reconcileAuthenticatedUID:(nullable NSString *)uid;
+ (void)updateBindingForUID:(NSString *)uid leaseExpiresAtMillis:(double)lease;

+ (BOOL)isNewOrderPayload:(NSDictionary *)payload;
+ (BOOL)isReminderRequest:(UNNotificationRequest *)request;
+ (BOOL)isCurrentReminderRequest:(UNNotificationRequest *)request;
+ (nullable NSString *)eligibleEpochForPayload:(NSDictionary *)payload;

/// Prepares (or reuses cached) <=28.5s looped audio file in the shared App Group's
/// `Library/Sounds` directory from `sourceURL`. Returns the filename suitable for
/// `[UNNotificationSound soundNamed:]`, or nil if looping is unnecessary or fails.
+ (nullable NSString *)ensureLoopedSoundNamed:(NSString *)outputFileName
                                fromSourceURL:(NSURL *)sourceURL
                                  outDuration:(nullable NSTimeInterval *)outDuration;

/// Pre-warms the fallback looped sound from the app/extension bundle.
+ (void)prewarmFallbackLoopedSoundInBundle:(NSBundle *)bundle;

/// Returns the playback duration (in seconds) of an audio file at `url`, or 0 if unreadable.
+ (NSTimeInterval)audioDurationForURL:(NSURL *)url;

/// Schedules staggered repeat reminders (continuous burst + indefinite 60s repeating tail)
/// for `epoch` until the user opens the Admin app.
+ (void)scheduleForContent:(UNNotificationContent *)content
                 soundName:(nullable NSString *)soundName
             soundDuration:(NSTimeInterval)soundDuration
                     epoch:(NSString *)epoch
                completion:(dispatch_block_t)completion;

/// Backstop invoked from AppDelegate's `didReceiveRemoteNotification:fetchCompletionHandler:`
/// when the app wakes in the background. No-ops if the extension already scheduled reminders.
+ (void)ensureScheduledFromAppBackgroundForPayload:(NSDictionary *)payload
                                            bundle:(NSBundle *)bundle
                                        completion:(dispatch_block_t)completion;

/// Plays a single short fallback chime in the rare race where a looped alert arrives
/// just as the app becomes active in the foreground.
+ (void)playSingleFallbackAlertSoundInBundle:(NSBundle *)bundle;

/// Removes old cached looped audio files from `<AppGroup>/Library/Sounds`.
+ (void)pruneStaleLoopedSoundsKeepingFileName:(nullable NSString *)keepFileName;

@end

NS_ASSUME_NONNULL_END
