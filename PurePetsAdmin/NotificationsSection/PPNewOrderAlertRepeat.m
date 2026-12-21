#import "PPNewOrderAlertRepeat.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <math.h>
#import <string.h>
#import <sys/file.h>
#import <fcntl.h>
#import <unistd.h>

static NSString *const PPRepeatGroup = @"group.Ali-Ahmed.PurePetsAdmin.notifications";
static NSString *const PPRepeatPrefix = @"pp.admin.new-order-repeat.";
static NSString *const PPRepeatThreadIdentifier = @"pp.admin.new-order-repeat";
static NSString *const PPFallbackSoundFileName = @"admin-notification.caf";
static NSString *const PPFallbackLoopedSoundFileName = @"admin_order_loop_fallback_v1.caf";

static NSTimeInterval const PPRepeatInterval = 60.0;       // iOS minimum for repeats=YES triggers
static NSUInteger const PPBurstSlotCount = 30;             // 30 fill-ins + 1 loop = 31 of 64 iOS slots
static NSTimeInterval const PPLoopMaxDuration = 28.0;      // Strictly under iOS 30.0s notification audio limit
static NSTimeInterval const PPLoopGapSeconds = 0.45;       // Rhythmic pause between repeated chimes
static AVAudioFrameCount const PPStreamChunkFrames = 16384; // Small streaming buffer (< 256 KB) for extension RAM safety

static BOOL PPRepeatMatchesPattern(NSString *value, NSString *pattern) {
    return [value isKindOfClass:NSString.class] &&
           [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSURL *PPRepeatGroupURL(void) {
    return [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:PPRepeatGroup];
}

static NSURL *PPRepeatSoundsDirectoryURL(void) {
    NSURL *group = PPRepeatGroupURL();
    if (!group) return nil;
    NSURL *directory = [group URLByAppendingPathComponent:@"Library/Sounds" isDirectory:YES];
    NSError *error = nil;
    BOOL ok = [NSFileManager.defaultManager createDirectoryAtURL:directory
                                     withIntermediateDirectories:YES
                                                      attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication}
                                                           error:&error];
    return ok ? directory : nil;
}

// A short interprocess transaction with an atomic state file prevents a slow
// notification-extension download from creating a new alarm after app opening.
// Lock is always unlocked and closed before returning (never held across suspension).
static NSDictionary *PPRepeatState(BOOL write, void (^change)(NSMutableDictionary *)) {
    NSURL *group = PPRepeatGroupURL();
    if (!group) return nil;
    NSURL *lock = [group URLByAppendingPathComponent:@"order-reminder.lock"];
    NSURL *stateURL = [group URLByAppendingPathComponent:@"order-reminder.plist"];
    int fd = open(lock.fileSystemRepresentation, O_CREAT | O_RDWR, 0600);
    if (fd < 0) return nil;
    if (flock(fd, LOCK_EX) != 0) { close(fd); return nil; }
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfURL:stateURL];
    BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:stateURL.path];
    NSMutableDictionary *state = saved ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    if (!saved && exists) { flock(fd, LOCK_UN); close(fd); return nil; }
    if (!state[@"enabled"]) state[@"enabled"] = @YES;
    if (!state[@"allowed"]) state[@"allowed"] = @YES;
    if (!state[@"foreground"]) state[@"foreground"] = @NO;
    if (![state[@"epoch"] isKindOfClass:NSString.class]) {
        state[@"epoch"] = NSUUID.UUID.UUIDString;
        // Don't expose an epoch that was never persisted.
        write = YES;
    }
    if (change) change(state);
    BOOL ok = YES;
    if (write) {
        NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        ok = [bytes writeToURL:stateURL options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:NULL];
    }
    flock(fd, LOCK_UN);
    close(fd);
    return ok ? [state copy] : nil;
}

static NSString *PPRepeatLegacyIdentifier(NSString *epoch) {
    return [PPRepeatPrefix stringByAppendingString:epoch];
}

static NSString *PPRepeatLoopIdentifier(NSString *epoch) {
    return [NSString stringWithFormat:@"%@%@.loop", PPRepeatPrefix, epoch];
}

static NSString *PPRepeatBurstIdentifier(NSString *epoch, NSUInteger index) {
    return [NSString stringWithFormat:@"%@%@.burst.%lu", PPRepeatPrefix, epoch, (unsigned long)index];
}

static NSArray<NSString *> *PPRepeatIdentifiersForEpoch(NSString *epoch) {
    if (!epoch.length) return @[];
    NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithCapacity:PPBurstSlotCount + 2];
    [ids addObject:PPRepeatLegacyIdentifier(epoch)];
    [ids addObject:PPRepeatLoopIdentifier(epoch)];
    for (NSUInteger i = 0; i < PPBurstSlotCount; i++) {
        [ids addObject:PPRepeatBurstIdentifier(epoch, i)];
    }
    return ids;
}

static BOOL PPRepeatIdentifierBelongsToEpoch(NSString *identifier, NSString *epoch) {
    if (!identifier.length || !epoch.length) return NO;
    if ([identifier isEqualToString:PPRepeatLegacyIdentifier(epoch)]) return YES;
    NSString *scopedPrefix = [NSString stringWithFormat:@"%@%@.", PPRepeatPrefix, epoch];
    return [identifier hasPrefix:scopedPrefix];
}

static void PPRepeatCancelEpoch(NSString *epoch) {
    NSArray<NSString *> *ids = PPRepeatIdentifiersForEpoch(epoch);
    if (!ids.count) return;
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center removePendingNotificationRequestsWithIdentifiers:ids];
    [center removeDeliveredNotificationsWithIdentifiers:ids];
}

static NSString *PPRepeatRotate(NSMutableDictionary *state) {
    NSString *previous = state[@"epoch"];
    state[@"epoch"] = NSUUID.UUID.UUIDString;
    [state removeObjectForKey:@"lastSoundName"];
    [state removeObjectForKey:@"lastSoundDuration"];
    [state removeObjectForKey:@"lastTitle"];
    return previous;
}

// Pick a clean divisor of 60s so non-repeating burst notifications never collide
// with the 60s repeating trigger at 60, 120, 180, ...
static NSTimeInterval PPBurstStepForSoundDuration(NSTimeInterval duration) {
    if (!isfinite(duration) || duration <= 0) return 30.0;
    NSTimeInterval minCadence = duration + 1.5;
    if (minCadence <= 10.0) return 10.0;
    if (minCadence <= 15.0) return 15.0;
    if (minCadence <= 20.0) return 20.0;
    return 30.0;
}

static NSArray<NSNumber *> *PPBurstOffsetsForSoundDuration(NSTimeInterval duration) {
    NSTimeInterval step = PPBurstStepForSoundDuration(duration);
    NSMutableArray<NSNumber *> *offsets = [NSMutableArray arrayWithCapacity:PPBurstSlotCount];
    NSTimeInterval current = step;
    while (offsets.count < PPBurstSlotCount) {
        NSInteger rounded = (NSInteger)llround(current);
        if (rounded % 60 != 0) {
            [offsets addObject:@(current)];
        }
        current += step;
    }
    return offsets;
}

static BOOL PPRepeatPrefersEnglish(NSDictionary *state) {
    NSString *lang = [state[@"lang"] isKindOfClass:NSString.class] ? state[@"lang"] : nil;
    if (lang.length > 0) {
        return [lang.lowercaseString hasPrefix:@"en"];
    }
    NSString *preferred = NSLocale.preferredLanguages.firstObject;
    return preferred.length > 0 && [preferred.lowercaseString hasPrefix:@"en"];
}

static NSString *PPTrimmedTitleFromAlert(id alertObj) {
    NSString *raw = nil;
    if ([alertObj isKindOfClass:NSDictionary.class]) {
        id title = ((NSDictionary *)alertObj)[@"title"];
        if ([title isKindOfClass:NSString.class]) raw = title;
    } else if ([alertObj isKindOfClass:NSString.class]) {
        raw = alertObj;
    }
    if (!raw.length) return @"";
    return [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

@implementation PPNewOrderAlertRepeat

+ (BOOL)readEnabled {
    NSDictionary *state = PPRepeatState(NO, nil);
    return state ? [state[@"enabled"] boolValue] : YES;
}

+ (void)setRepeatEnabled:(BOOL)enabled {
    __block NSString *oldEpoch = nil;
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        state[@"enabled"] = @(enabled);
        if (!enabled) oldEpoch = PPRepeatRotate(state);
    });
    PPRepeatCancelEpoch(oldEpoch);
}

+ (void)setSoundAndOrderAllowed:(BOOL)allowed {
    __block NSString *oldEpoch = nil;
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        state[@"allowed"] = @(allowed);
        if (!allowed) oldEpoch = PPRepeatRotate(state);
    });
    PPRepeatCancelEpoch(oldEpoch);
}

+ (void)setLanguageCode:(NSString *)languageCode {
    NSString *trimmed = [languageCode isKindOfClass:NSString.class]
        ? [languageCode stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
        : @"";
    if (!trimmed.length) return;
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        state[@"lang"] = trimmed;
    });
}

+ (BOOL)isAppInForeground {
    NSDictionary *state = PPRepeatState(NO, nil);
    return state ? [state[@"foreground"] boolValue] : NO;
}

+ (void)setAppInForeground:(BOOL)foreground {
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        state[@"foreground"] = @(foreground);
    });
}

+ (void)acknowledgeOpen {
    NSDate *openedAt = [NSDate date];
    __block NSString *oldEpoch = nil;
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        oldEpoch = PPRepeatRotate(state);
        state[@"foreground"] = @YES;
    });
    PPRepeatCancelEpoch(oldEpoch);

    // Reconcile any orphaned pending requests from an interrupted extension callback.
    // Re-read the current epoch when the async result arrives, so a newer order
    // received after this opening is not canceled by an old sweep.
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center getPendingNotificationRequestsWithCompletionHandler:^(NSArray<UNNotificationRequest *> *requests) {
        NSString *current = PPRepeatState(NO, nil)[@"epoch"];
        NSMutableArray<NSString *> *stale = [NSMutableArray array];
        for (UNNotificationRequest *request in requests) {
            if ([self isReminderRequest:request] &&
                (!current.length || !PPRepeatIdentifierBelongsToEpoch(request.identifier, current))) {
                [stale addObject:request.identifier];
            }
        }
        if (stale.count) {
            [center removePendingNotificationRequestsWithIdentifiers:stale];
            [center removeDeliveredNotificationsWithIdentifiers:stale];
        }
    }];

    // Remove delivered reminder banners AND delivered new-order pushes received before
    // this app open so iOS immediately cuts off any in-progress 28s notification audio
    // even when the user opens Admin from the Home Screen instead of tapping the banner.
    [center getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *notifications) {
        NSString *current = PPRepeatState(NO, nil)[@"epoch"];
        NSMutableArray<NSString *> *toRemove = [NSMutableArray array];
        for (UNNotification *notification in notifications) {
            UNNotificationRequest *req = notification.request;
            BOOL isStaleReminder = [self isReminderRequest:req] &&
                (!current.length || !PPRepeatIdentifierBelongsToEpoch(req.identifier, current));
            BOOL isDeliveredNewOrderBeforeOpen = [self isNewOrderPayload:req.content.userInfo] &&
                ([notification.date timeIntervalSinceDate:openedAt] <= 0.5);
            if (isStaleReminder || isDeliveredNewOrderBeforeOpen) {
                [toRemove addObject:req.identifier];
            }
        }
        if (toRemove.count) {
            [center removeDeliveredNotificationsWithIdentifiers:toRemove];
        }
    }];
}

+ (void)reconcileAuthenticatedUID:(NSString *)uid {
    __block NSString *oldEpoch = nil;
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        if (!uid.length || ![state[@"uid"] isEqualToString:uid]) {
            if (state[@"uid"]) oldEpoch = PPRepeatRotate(state);
            [state removeObjectForKey:@"uid"];
            [state removeObjectForKey:@"lease"];
        }
    });
    PPRepeatCancelEpoch(oldEpoch);
}

+ (void)updateBindingForUID:(NSString *)uid leaseExpiresAtMillis:(double)lease {
    if (!uid.length || !(lease > NSDate.date.timeIntervalSince1970 * 1000.0)) return;
    __block NSString *oldEpoch = nil;
    PPRepeatState(YES, ^(NSMutableDictionary *state) {
        if (state[@"uid"] && ![state[@"uid"] isEqualToString:uid]) oldEpoch = PPRepeatRotate(state);
        state[@"uid"] = uid;
        state[@"lease"] = @(lease);
    });
    PPRepeatCancelEpoch(oldEpoch);
}

+ (BOOL)isNewOrderPayload:(NSDictionary *)payload {
    if (![payload isKindOfClass:NSDictionary.class]) return NO;
    return [payload[@"schemaVersion"] isEqual:@"2"] &&
           [payload[@"targetApp"] isEqual:@"admin_ios"] &&
           [payload[@"eventType"] isEqual:@"staff.order.created"] &&
           [payload[@"scope"] isEqual:@"staff.orders"];
}

+ (BOOL)isReminderRequest:(UNNotificationRequest *)request {
    return [request.identifier hasPrefix:PPRepeatPrefix] &&
           [request.trigger isKindOfClass:UNTimeIntervalNotificationTrigger.class];
}

+ (BOOL)isCurrentReminderRequest:(UNNotificationRequest *)request {
    if (![self isReminderRequest:request]) return NO;
    NSString *epoch = [self eligibleEpochForPayload:request.content.userInfo];
    return epoch.length && PPRepeatIdentifierBelongsToEpoch(request.identifier, epoch);
}

+ (NSString *)eligibleEpochForPayload:(NSDictionary *)payload {
    if (![self isNewOrderPayload:payload]) return nil;
    NSDictionary *state = PPRepeatState(NO, nil);
    NSString *uid = [payload[@"targetUid"] isKindOfClass:NSString.class] ? payload[@"targetUid"] : nil;
    if (!state || ![state[@"enabled"] boolValue] || ![state[@"allowed"] boolValue] ||
        !uid.length || ![state[@"uid"] isEqualToString:uid] ||
        !([state[@"lease"] doubleValue] > NSDate.date.timeIntervalSince1970 * 1000.0)) return nil;
    return state[@"epoch"];
}

+ (NSTimeInterval)audioDurationForURL:(NSURL *)url {
    if (!url) return 0;
    AVAudioFile *audio = [[AVAudioFile alloc] initForReading:url error:NULL];
    if (!audio || audio.fileFormat.sampleRate <= 0 || audio.length <= 0) return 0;
    double duration = (double)audio.length / audio.fileFormat.sampleRate;
    return (isfinite(duration) && duration > 0) ? duration : 0;
}

+ (NSString *)ensureLoopedSoundNamed:(NSString *)outputFileName
                       fromSourceURL:(NSURL *)sourceURL
                         outDuration:(NSTimeInterval *)outDuration {
    if (!PPRepeatMatchesPattern(outputFileName, @"^[A-Za-z0-9._-]{1,120}\\.caf$") || !sourceURL) {
        return nil;
    }
    NSURL *soundsDir = PPRepeatSoundsDirectoryURL();
    if (!soundsDir) return nil;

    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *destURL = [soundsDir URLByAppendingPathComponent:outputFileName];
    if ([fm fileExistsAtPath:destURL.path]) {
        NSTimeInterval cachedDuration = [self audioDurationForURL:destURL];
        if (cachedDuration > 0.05 && cachedDuration < 29.5) {
            if (outDuration) *outDuration = cachedDuration;
            return outputFileName;
        }
        [fm removeItemAtURL:destURL error:NULL];
    }

    NSError *error = nil;
    AVAudioFile *sourceFile = [[AVAudioFile alloc] initForReading:sourceURL
                                                     commonFormat:AVAudioPCMFormatFloat32
                                                      interleaved:NO
                                                            error:&error];
    if (!sourceFile || error) return nil;

    AVAudioFormat *procFormat = sourceFile.processingFormat;
    double sampleRate = procFormat.sampleRate;
    AVAudioChannelCount channels = procFormat.channelCount;
    AVAudioFramePosition sourceFrames = sourceFile.length;
    if (sampleRate <= 0 || channels < 1 || channels > 2 || sourceFrames <= 0) return nil;

    NSTimeInterval sourceDuration = (double)sourceFrames / sampleRate;
    if (!isfinite(sourceDuration) || sourceDuration <= 0.05 || sourceDuration >= 30.0) return nil;

    if (sourceDuration >= PPLoopMaxDuration) {
        if (outDuration) *outDuration = sourceDuration;
        return nil;
    }

    NSTimeInterval cycle = sourceDuration + PPLoopGapSeconds;
    NSUInteger copies = 1 + (NSUInteger)floor((PPLoopMaxDuration - sourceDuration) / cycle);
    if (copies < 2) {
        if (outDuration) *outDuration = sourceDuration;
        return nil;
    }
    if (copies > 40) copies = 40;

    NSURL *tempURL = [soundsDir URLByAppendingPathComponent:[NSString stringWithFormat:@".tmp_%@.caf", NSUUID.UUID.UUIDString]];
    NSDictionary *outputSettings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @(sampleRate),
        AVNumberOfChannelsKey: @(channels),
        AVLinearPCMBitDepthKey: @16,
        AVLinearPCMIsFloatKey: @NO,
        AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsNonInterleaved: @NO,
    };

    AVAudioFile *outFile = [[AVAudioFile alloc] initForWriting:tempURL
                                                      settings:outputSettings
                                                  commonFormat:AVAudioPCMFormatFloat32
                                                   interleaved:NO
                                                         error:&error];
    if (!outFile || error) {
        [fm removeItemAtURL:tempURL error:NULL];
        return nil;
    }

    AVAudioPCMBuffer *chunk = [[AVAudioPCMBuffer alloc] initWithPCMFormat:procFormat frameCapacity:PPStreamChunkFrames];
    AVAudioFrameCount gapFrames = (AVAudioFrameCount)llround(PPLoopGapSeconds * sampleRate);
    AVAudioPCMBuffer *silence = nil;
    if (gapFrames > 0) {
        silence = [[AVAudioPCMBuffer alloc] initWithPCMFormat:procFormat frameCapacity:gapFrames];
        if (!silence || !silence.floatChannelData) {
            outFile = nil;
            [fm removeItemAtURL:tempURL error:NULL];
            return nil;
        }
        silence.frameLength = gapFrames;
        for (AVAudioChannelCount ch = 0; ch < channels; ch++) {
            memset(silence.floatChannelData[ch], 0, (size_t)gapFrames * sizeof(float));
        }
    }
    if (!chunk) {
        outFile = nil;
        [fm removeItemAtURL:tempURL error:NULL];
        return nil;
    }

    BOOL failed = NO;
    for (NSUInteger copyIndex = 0; copyIndex < copies && !failed; copyIndex++) {
        sourceFile.framePosition = 0;
        while (sourceFile.framePosition < sourceFrames) {
            AVAudioFramePosition left = sourceFrames - sourceFile.framePosition;
            AVAudioFrameCount toRead = (AVAudioFrameCount)(left < (AVAudioFramePosition)PPStreamChunkFrames ? left : (AVAudioFramePosition)PPStreamChunkFrames);
            chunk.frameLength = 0;
            if (![sourceFile readIntoBuffer:chunk frameCount:toRead error:&error] || chunk.frameLength == 0) {
                failed = YES;
                break;
            }
            if (![outFile writeFromBuffer:chunk error:&error]) {
                failed = YES;
                break;
            }
        }
        if (!failed && (copyIndex + 1 < copies) && silence) {
            if (![outFile writeFromBuffer:silence error:&error]) {
                failed = YES;
                break;
            }
        }
    }

    // Flush and close CAF container before reading duration or moving atomically.
    outFile = nil;
    sourceFile = nil;

    if (failed) {
        [fm removeItemAtURL:tempURL error:NULL];
        return nil;
    }

    NSTimeInterval writtenDuration = [self audioDurationForURL:tempURL];
    if (writtenDuration <= 0.05 || writtenDuration >= 29.5) {
        [fm removeItemAtURL:tempURL error:NULL];
        return nil;
    }

    [fm setAttributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication}
         ofItemAtPath:tempURL.path
                error:NULL];

    if (![fm moveItemAtURL:tempURL toURL:destURL error:NULL]) {
        [fm removeItemAtURL:tempURL error:NULL];
        NSTimeInterval existingDuration = [self audioDurationForURL:destURL];
        if (existingDuration <= 0.05 || existingDuration >= 29.5) return nil;
        if (outDuration) *outDuration = existingDuration;
        return outputFileName;
    }

    if (outDuration) *outDuration = writtenDuration;
    return outputFileName;
}

+ (void)prewarmFallbackLoopedSoundInBundle:(NSBundle *)bundle {
    NSURL *fallbackURL = [bundle URLForResource:@"admin-notification" withExtension:@"caf"];
    if (!fallbackURL) return;
    [self ensureLoopedSoundNamed:PPFallbackLoopedSoundFileName fromSourceURL:fallbackURL outDuration:NULL];
}

+ (void)scheduleForContent:(UNNotificationContent *)content
                 soundName:(NSString *)soundName
             soundDuration:(NSTimeInterval)soundDuration
                     epoch:(NSString *)epoch
                completion:(dispatch_block_t)completion {
    dispatch_block_t finish = completion ?: ^{};
    if (!epoch.length || ![self isNewOrderPayload:content.userInfo] ||
        ![[self eligibleEpochForPayload:content.userInfo] isEqualToString:epoch] ||
        [self isAppInForeground]) {
        finish();
        return;
    }

    UNNotificationSound *effectiveSound = soundName.length
        ? [UNNotificationSound soundNamed:soundName]
        : content.sound;
    if (!effectiveSound) {
        finish();
        return;
    }

    // Record the resolved sound/title for this epoch so the AppDelegate background
    // backstop can reuse the exact same looped audio if the extension is interrupted.
    NSString *trimmedTitle = [content.title isKindOfClass:NSString.class]
        ? [content.title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
        : @"";
    NSDictionary *stateSnapshot = PPRepeatState(YES, ^(NSMutableDictionary *state) {
        if (![state[@"epoch"] isEqualToString:epoch]) return;
        if (soundName.length) state[@"lastSoundName"] = soundName;
        if (isfinite(soundDuration) && soundDuration > 0) state[@"lastSoundDuration"] = @(soundDuration);
        if (trimmedTitle.length) state[@"lastTitle"] = trimmedTitle;
    });

    if (!stateSnapshot || ![stateSnapshot[@"epoch"] isEqualToString:epoch] || [stateSnapshot[@"foreground"] boolValue]) {
        finish();
        return;
    }

    BOOL isEnglish = PPRepeatPrefersEnglish(stateSnapshot);

    // One reminder schedule per unopened epoch, not one multiplying loop per order.
    // Never copy Firebase Storage bearer URLs or expose private order details repeatedly.
    UNMutableNotificationContent *reminder = [UNMutableNotificationContent new];
    reminder.title = trimmedTitle.length ? trimmedTitle : (isEnglish ? @"New order received" : @"طلب جديد");
    reminder.body = isEnglish
        ? @"Open Admin to review the new order."
        : @"افتح تطبيق الإدارة لمراجعة الطلب الجديد.";
    reminder.sound = effectiveSound;
    reminder.threadIdentifier = PPRepeatThreadIdentifier;
    if (@available(iOS 15.0, *)) {
        reminder.interruptionLevel = UNNotificationInterruptionLevelActive;
        reminder.relevanceScore = 1.0;
    }

    NSMutableDictionary *routing = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"schemaVersion", @"targetApp", @"targetUid", @"notificationId", @"eventType", @"scope", @"route", @"routeVersion", @"orderId", @"orderID", @"contextId", @"contextType"]) {
        id value = content.userInfo[key];
        if ([value isKindOfClass:NSString.class]) routing[key] = value;
    }
    reminder.userInfo = routing;

    NSArray<NSNumber *> *burstOffsets = PPBurstOffsetsForSoundDuration(soundDuration);
    NSMutableArray<UNNotificationRequest *> *requests = [NSMutableArray arrayWithCapacity:burstOffsets.count + 1];

    // Queue the immediate first fill-in (e.g. +30s) and the infinite 60s repeating trigger
    // FIRST so even under tight extension deadline pressure, repeating is guaranteed.
    if (burstOffsets.count > 0) {
        UNTimeIntervalNotificationTrigger *firstBurst = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:burstOffsets[0].doubleValue repeats:NO];
        [requests addObject:[UNNotificationRequest requestWithIdentifier:PPRepeatBurstIdentifier(epoch, 0)
                                                                 content:[reminder copy]
                                                                 trigger:firstBurst]];
    }
    UNTimeIntervalNotificationTrigger *loopTrigger = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:PPRepeatInterval repeats:YES];
    [requests addObject:[UNNotificationRequest requestWithIdentifier:PPRepeatLoopIdentifier(epoch)
                                                             content:[reminder copy]
                                                             trigger:loopTrigger]];
    for (NSUInteger i = 1; i < burstOffsets.count; i++) {
        UNTimeIntervalNotificationTrigger *burstTrigger = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:burstOffsets[i].doubleValue repeats:NO];
        [requests addObject:[UNNotificationRequest requestWithIdentifier:PPRepeatBurstIdentifier(epoch, i)
                                                                 content:[reminder copy]
                                                                 trigger:burstTrigger]];
    }

    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    dispatch_group_t group = dispatch_group_create();
    for (UNNotificationRequest *request in requests) {
        dispatch_group_enter(group);
        [center addNotificationRequest:request withCompletionHandler:^(NSError *error) {
            if (error) {
                NSLog(@"[AdminNewOrderRepeat] Could not schedule reminder %@ (code=%ld)", request.identifier, (long)error.code);
            }
            dispatch_group_leave(group);
        }];
    }

    dispatch_group_notify(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // App opening, disable, or logout may have raced the asynchronous adds.
        if (![[self eligibleEpochForPayload:content.userInfo] isEqualToString:epoch] || [self isAppInForeground]) {
            PPRepeatCancelEpoch(epoch);
        }
        finish();
    });
}

+ (void)ensureScheduledFromAppBackgroundForPayload:(NSDictionary *)payload
                                            bundle:(NSBundle *)bundle
                                        completion:(dispatch_block_t)completion {
    dispatch_block_t finish = completion ?: ^{};
    NSString *epoch = [self eligibleEpochForPayload:payload];
    if (!epoch.length || [self isAppInForeground]) {
        finish();
        return;
    }

    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center getPendingNotificationRequestsWithCompletionHandler:^(NSArray<UNNotificationRequest *> *requests) {
        BOOL hasLoop = NO;
        BOOL hasFirstBurst = NO;
        NSString *loopID = PPRepeatLoopIdentifier(epoch);
        NSString *firstBurstID = PPRepeatBurstIdentifier(epoch, 0);
        for (UNNotificationRequest *request in requests) {
            if ([request.identifier isEqualToString:loopID]) hasLoop = YES;
            if ([request.identifier isEqualToString:firstBurstID]) hasFirstBurst = YES;
        }
        if (hasLoop && hasFirstBurst) {
            // Extension already scheduled the complete repeating chain for this epoch.
            finish();
            return;
        }

        // Re-check eligibility and foreground state before scheduling from the background app process.
        if (![[self eligibleEpochForPayload:payload] isEqualToString:epoch] || [self isAppInForeground]) {
            finish();
            return;
        }

        NSDictionary *state = PPRepeatState(NO, nil);
        NSString *soundName = nil;
        NSTimeInterval soundDuration = 0;

        NSString *savedSoundName = [state[@"lastSoundName"] isKindOfClass:NSString.class] ? state[@"lastSoundName"] : nil;
        if (savedSoundName.length > 0) {
            NSURL *soundsDir = PPRepeatSoundsDirectoryURL();
            NSURL *savedURL = soundsDir ? [soundsDir URLByAppendingPathComponent:savedSoundName] : nil;
            if (savedURL && [NSFileManager.defaultManager fileExistsAtPath:savedURL.path]) {
                soundName = savedSoundName;
                soundDuration = [state[@"lastSoundDuration"] doubleValue];
                if (soundDuration <= 0) soundDuration = [self audioDurationForURL:savedURL];
            } else if ([savedSoundName isEqualToString:PPFallbackSoundFileName]) {
                soundName = PPFallbackSoundFileName;
            }
        }

        if (!soundName.length) {
            NSURL *fallbackURL = [bundle URLForResource:@"admin-notification" withExtension:@"caf"];
            if (fallbackURL) {
                soundName = [self ensureLoopedSoundNamed:PPFallbackLoopedSoundFileName
                                           fromSourceURL:fallbackURL
                                             outDuration:&soundDuration];
                if (!soundName.length) {
                    soundName = PPFallbackSoundFileName;
                    soundDuration = [self audioDurationForURL:fallbackURL];
                }
            } else {
                soundName = PPFallbackSoundFileName;
            }
        }

        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        NSDictionary *aps = [payload[@"aps"] isKindOfClass:NSDictionary.class] ? payload[@"aps"] : nil;
        NSString *title = PPTrimmedTitleFromAlert(aps[@"alert"]);
        if (!title.length && [state[@"lastTitle"] isKindOfClass:NSString.class]) {
            title = state[@"lastTitle"];
        }
        content.title = title;
        content.userInfo = payload;
        content.sound = [UNNotificationSound soundNamed:soundName];

        [self scheduleForContent:content
                       soundName:soundName
                   soundDuration:soundDuration
                           epoch:epoch
                      completion:finish];
    }];
}

+ (void)playSingleFallbackAlertSoundInBundle:(NSBundle *)bundle {
    NSDictionary *state = PPRepeatState(NO, nil);
    if (state && ![state[@"allowed"] boolValue]) return;
    NSURL *url = [bundle URLForResource:@"admin-notification" withExtension:@"caf"];
    if (!url) return;
    SystemSoundID soundID = 0;
    if (AudioServicesCreateSystemSoundID((__bridge CFURLRef)url, &soundID) == kAudioServicesNoError && soundID != 0) {
        AudioServicesPlaySystemSoundWithCompletion(soundID, ^{
            AudioServicesDisposeSystemSoundID(soundID);
        });
    }
}

+ (void)pruneStaleLoopedSoundsKeepingFileName:(NSString *)keepFileName {
    NSURL *soundsDir = PPRepeatSoundsDirectoryURL();
    if (!soundsDir) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSURL *cached in [fm contentsOfDirectoryAtURL:soundsDir includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:NULL]) {
        NSString *name = cached.lastPathComponent;
        BOOL isStaleTemp = [name hasPrefix:@".tmp_"] && [name hasSuffix:@".caf"];
        BOOL isLoopedGen = PPRepeatMatchesPattern(name, @"^new_order_loop_[0-9]{1,20}_v1\\.caf$");
        if (!isStaleTemp && !isLoopedGen) continue;
        if (keepFileName.length && [name isEqualToString:keepFileName]) continue;
        id modified = nil;
        [cached getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL];
        NSTimeInterval maxAge = isStaleTemp ? 3600.0 : (7.0 * 24.0 * 3600.0);
        if ([modified isKindOfClass:NSDate.class] && [modified timeIntervalSinceNow] < -maxAge) {
            [fm removeItemAtURL:cached error:NULL];
        }
    }
}

@end
