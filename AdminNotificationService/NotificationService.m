#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <math.h>
#import <string.h>

static NSString *const PPOrderSoundGroup = @"group.Ali-Ahmed.PurePetsAdmin.notifications";
static NSString *const PPSoundPath = @"/v0/b/pure-pets-49199.firebasestorage.app/o/app-audios%2Fnew_order_sound.wav";
static NSString *const PPFallbackSound = @"admin-notification.caf";
static const unsigned long long PPMaximumSoundBytes = 8ULL * 1024 * 1024;

static BOOL PPMatches(NSString *value, NSString *pattern) {
    return [value isKindOfClass:NSString.class] && [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

// Only the one public, owner-selected sound object is accepted. Never fetch an arbitrary push-supplied URL.
static NSURL *PPValidatedDownloadURL(id value, NSString *generation) {
    if (![value isKindOfClass:NSString.class] || !PPMatches(generation, @"^[0-9]{1,20}$")) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:value];
    if (![parts.scheme isEqualToString:@"https"] || ![parts.host isEqualToString:@"firebasestorage.googleapis.com"] ||
        ![parts.percentEncodedPath isEqualToString:PPSoundPath] || parts.user || parts.password || parts.port || parts.fragment) return nil;
    NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in parts.queryItems) {
        if (!item.value || query[item.name]) return nil;
        query[item.name] = item.value;
    }
    if (query.count != 3 || ![query[@"alt"] isEqualToString:@"media"] || ![query[@"generation"] isEqualToString:generation] ||
        !PPMatches(query[@"token"], @"^[A-Za-z0-9_-]{10,128}$")) return nil;
    return parts.URL;
}

static BOOL PPIsPlayableWAV(NSURL *url) {
    if (!url) return NO;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL];
    unsigned long long byteCount = [attributes fileSize];
    if (byteCount < 44 || byteCount > PPMaximumSoundBytes) return NO;
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:url error:NULL];
    if (!handle) return NO;
    NSData *header = [handle readDataOfLength:12];
    [handle closeFile];
    if (header.length != 12) return NO;
    const char *bytes = header.bytes;
    if (memcmp(bytes, "RIFF", 4) || memcmp(bytes + 8, "WAVE", 4)) return NO;
    AVAudioFile *audio = [[AVAudioFile alloc] initForReading:url error:NULL];
    if (!audio || audio.fileFormat.sampleRate <= 0 || audio.length <= 0) return NO;
    const AudioStreamBasicDescription *format = audio.fileFormat.streamDescription;
    if (!format || (format->mFormatID != kAudioFormatLinearPCM && format->mFormatID != kAudioFormatAppleIMA4 &&
                    format->mFormatID != kAudioFormatULaw && format->mFormatID != kAudioFormatALaw)) return NO;
    double duration = (double)audio.length / audio.fileFormat.sampleRate;
    return isfinite(duration) && duration > 0 && duration < 30.0;
}

@interface NotificationService : UNNotificationServiceExtension <NSURLSessionTaskDelegate>
@property (nonatomic, copy) void (^handler)(UNNotificationContent *);
@property (nonatomic, strong) UNMutableNotificationContent *content;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDownloadTask *task;
@end

@implementation NotificationService

- (void)finishWithSound:(NSString *)name {
    void (^handler)(UNNotificationContent *) = nil;
    UNNotificationContent *result = nil;
    @synchronized (self) {
        if (!self.handler) return;
        if (name) self.content.sound = [UNNotificationSound soundNamed:name];
        handler = self.handler;
        result = [self.content copy];
        self.handler = nil;
        [self.task cancel];
        [self.session invalidateAndCancel];
        self.task = nil;
        self.session = nil;
    }
    handler(result);
}

- (void)didReceiveNotificationRequest:(UNNotificationRequest *)request withContentHandler:(void (^)(UNNotificationContent *))contentHandler {
    self.handler = contentHandler;
    self.content = [request.content mutableCopy];
    NSDictionary *info = self.content.userInfo;
    if (![info[@"targetApp"] isEqual:@"admin_ios"] || ![info[@"schemaVersion"] isEqual:@"2"]) {
        [self finishWithSound:nil];
        return;
    }
    if (![info[@"eventType"] isEqual:@"staff.order.created"] || ![info[@"scope"] isEqual:@"staff.orders"]) {
        // Enforce new-order-only even while older backend revisions are still rolling out.
        if (self.content.sound) self.content.sound = UNNotificationSound.defaultSound;
        [self finishWithSound:nil];
        return;
    }
    self.content.sound = [UNNotificationSound soundNamed:PPFallbackSound];
    NSString *generation = info[@"adminOrderSoundGeneration"];
    NSURL *downloadURL = PPValidatedDownloadURL(info[@"adminOrderSoundURL"], generation);
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:PPOrderSoundGroup];
    if (!downloadURL || !group) { [self finishWithSound:nil]; return; }
    NSURL *directory = [group URLByAppendingPathComponent:@"Library/Sounds" isDirectory:YES];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} error:NULL]) {
        [self finishWithSound:nil]; return;
    }
    NSString *fileName = [NSString stringWithFormat:@"new_order_sound_%@.wav", generation];
    NSURL *file = [directory URLByAppendingPathComponent:fileName];
    if (PPIsPlayableWAV(file)) { [self finishWithSound:fileName]; return; }

    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = 6;
    config.timeoutIntervalForResource = 8;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    NSMutableURLRequest *download = [NSMutableURLRequest requestWithURL:downloadURL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:6];
    [download setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];
    __weak typeof(self) weakSelf = self;
    self.task = [self.session downloadTaskWithRequest:download completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error || ![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)response).statusCode != 200 ||
            ![PPValidatedDownloadURL(response.URL.absoluteString, generation) isEqual:downloadURL] || !PPIsPlayableWAV(location)) {
            [strongSelf finishWithSound:nil]; return;
        }
        // The filename includes the immutable Storage generation; concurrent deliveries cannot overwrite another version.
        if (!PPIsPlayableWAV(file)) {
            if ([fm fileExistsAtPath:file.path]) [fm removeItemAtURL:file error:NULL];
            if (![fm moveItemAtURL:location toURL:file error:NULL] && !PPIsPlayableWAV(file)) {
                [strongSelf finishWithSound:nil]; return;
            }
        }
        [fm setAttributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} ofItemAtPath:file.path error:NULL];
        if (!PPIsPlayableWAV(file)) { [strongSelf finishWithSound:nil]; return; }
        [strongSelf finishWithSound:fileName];
        // Retain recent generations for concurrent/delayed notifications, and discard old cache files.
        for (NSURL *cached in [fm contentsOfDirectoryAtURL:directory includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:NULL]) {
            if ([cached isEqual:file] || !PPMatches(cached.lastPathComponent, @"^new_order_sound_[0-9]{1,20}\\.wav$")) continue;
            id modified = nil;
            [cached getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL];
            if ([modified isKindOfClass:NSDate.class] && [modified timeIntervalSinceNow] < -7 * 24 * 3600) [fm removeItemAtURL:cached error:NULL];
        }
    }];
    [self.task resume];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(9 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [weakSelf finishWithSound:nil];
    });
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    // Do not permit bearer-token URLs to redirect to another host.
    completionHandler(nil);
}

- (void)serviceExtensionTimeWillExpire { [self finishWithSound:nil]; }
@end
