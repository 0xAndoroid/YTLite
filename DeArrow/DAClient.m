// SPDX-License-Identifier: MIT
// Video ID extraction (/vi/, /vi_webp/) adapted from itzzace/ytkace
// (Tweak/Features/SponsorBlock/DeArrow.mm, MIT License, Copyright (c) 2026 YTKACE contributors).

#import "DAInternal.h"

#import <ImageIO/ImageIO.h>
#import <math.h>
#import <os/lock.h>

@implementation DABrandingRecord

- (instancetype)initWithVideoID:(NSString *)videoID
                          title:(nullable NSString *)title
             thumbnailTimestamp:(nullable NSNumber *)thumbnailTimestamp {
    self = [super init];
    if (self) {
        _videoID = [videoID copy];
        _title = title.length > 0 ? [title copy] : nil;
        _thumbnailTimestamp = thumbnailTimestamp;
    }
    return self;
}

@end

static NSString *const DABrandingStoreKey = @"DeArrowBrandingCacheV1";
static const NSInteger DAStoreVersion = 1;
static const NSUInteger DAStoreLimit = 800;
static const NSUInteger DAMaxConcurrent = 4;
static NSUInteger DARequestsPerWindow = 90;
static NSTimeInterval DARateWindowSeconds = 60.0;
static const NSUInteger DAPendingLimit = 300;
static const NSTimeInterval DAPositiveTTL = 3600.0;
static const NSTimeInterval DANegativeTTL = 600.0;
static const NSTimeInterval DAThumbNegativeTTL = 300.0;

typedef void (^DABrandingCompletion)(DABrandingRecord *_Nullable record, BOOL networkError);
typedef void (^DAThumbnailCompletion)(UIImage *_Nullable image);

static os_unfair_lock DAClientLock = OS_UNFAIR_LOCK_INIT;
static NSURLSession *DASession;
static NSMutableDictionary<NSString *, NSDictionary *> *DAStore;
static NSCache<NSString *, UIImage *> *DAImageCache;
static NSMutableDictionary<NSString *, NSNumber *> *DAThumbNegativeUntil;
static NSMutableDictionary<NSString *, NSMutableArray<DABrandingCompletion> *> *DABrandingWaiters;
static NSMutableDictionary<NSString *, NSURLSessionDataTask *> *DABrandingTasks;
static NSMutableArray<NSString *> *DAPendingVideoIDs;
static NSMutableDictionary<NSString *, NSMutableArray<DAThumbnailCompletion> *> *DAThumbWaiters;
static NSMutableDictionary<NSString *, NSURLSessionDataTask *> *DAThumbTasks;
static NSUInteger DAActiveBrandingRequests;
static NSUInteger DAWindowCount;
static NSTimeInterval DAWindowStart;
static BOOL DAPersistScheduled;
static BOOL DAPumpRetryScheduled;
static uint64_t DACacheEpoch;

static NSString *DABrandingBaseURL = @"https://sponsor.ajay.app/api/branding";
static NSString *const DAThumbnailBaseURL = @"https://dearrow-thumb.ajay.app/api/v1/getThumbnail";

static void DAPumpQueue(void);

#ifdef DEARROW_DISABLE_AUTO_START
void DASetRateLimitForTesting(NSUInteger requestsPerWindow, NSTimeInterval windowSeconds,
                              NSString *brandingBaseURL) {
    os_unfair_lock_lock(&DAClientLock);
    DARequestsPerWindow = requestsPerWindow > 0 ? requestsPerWindow : 90;
    DARateWindowSeconds = windowSeconds > 0.0 ? windowSeconds : 60.0;
    DAWindowCount = 0;
    DAWindowStart = 0.0;
    DAPumpRetryScheduled = NO;
    DABrandingBaseURL = brandingBaseURL.length > 0
        ? [brandingBaseURL copy] : @"https://sponsor.ajay.app/api/branding";
    os_unfair_lock_unlock(&DAClientLock);
}
#endif

NSString *DAValidateVideoID(NSString *candidate) {
    if (![candidate isKindOfClass:NSString.class] || candidate.length != 11) return nil;
    for (NSUInteger i = 0; i < 11; i++) {
        unichar c = [candidate characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9') || c == '-' || c == '_';
        if (!ok) return nil;
    }
    return candidate;
}

NSString *DAExtractVideoIDFromURLString(NSString *urlString) {
    if (![urlString isKindOfClass:NSString.class] || urlString.length == 0) return nil;
    if ([urlString rangeOfString:@"/vi"].location == NSNotFound) return nil;
    static NSRegularExpression *regex;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression
            regularExpressionWithPattern:@"/(?:vi|vi_webp)/([A-Za-z0-9_-]{11})(?:/|$)"
                                 options:0
                                   error:nil];
    });
    NSTextCheckingResult *match =
        [regex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
    if (!match || match.numberOfRanges < 2) return nil;
    return DAValidateVideoID([urlString substringWithRange:[match rangeAtIndex:1]]);
}

static BOOL DANumberBool(id value) {
    return [value isKindOfClass:NSNumber.class] && [(NSNumber *)value boolValue];
}

static NSInteger DANumberInteger(id value, NSInteger fallback) {
    return [value isKindOfClass:NSNumber.class] ? [(NSNumber *)value integerValue] : fallback;
}

DABrandingRecord *DAParseBrandingJSON(NSString *videoID, id json) {
    NSString *validID = DAValidateVideoID(videoID);
    if (!validID || ![json isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *payload = (NSDictionary *)json;

    NSString *resolvedTitle = nil;
    NSArray *titles = [payload[@"titles"] isKindOfClass:NSArray.class] ? payload[@"titles"] : nil;
    NSDictionary *bestTitle = [titles.firstObject isKindOfClass:NSDictionary.class]
        ? titles.firstObject : nil;
    if (bestTitle) {
        BOOL locked = DANumberBool(bestTitle[@"locked"]);
        BOOL hasVotes = [bestTitle[@"votes"] isKindOfClass:NSNumber.class];
        BOOL trusted = locked || (hasVotes && DANumberInteger(bestTitle[@"votes"], -1) >= 0);
        BOOL isOriginal = DANumberBool(bestTitle[@"original"]);
        id rawTitle = bestTitle[@"title"];
        if (trusted && !isOriginal && [rawTitle isKindOfClass:NSString.class]) {
            NSString *cleaned = [(NSString *)rawTitle stringByReplacingOccurrencesOfString:@">"
                                                                                withString:@""];
            cleaned = [cleaned stringByTrimmingCharactersInSet:
                                   NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (cleaned.length > 0) resolvedTitle = cleaned;
        }
    }

    NSNumber *resolvedTimestamp = nil;
    NSArray *thumbnails = [payload[@"thumbnails"] isKindOfClass:NSArray.class]
        ? payload[@"thumbnails"] : nil;
    NSDictionary *bestThumb = [thumbnails.firstObject isKindOfClass:NSDictionary.class]
        ? thumbnails.firstObject : nil;
    if (bestThumb) {
        BOOL locked = DANumberBool(bestThumb[@"locked"]);
        BOOL hasVotes = [bestThumb[@"votes"] isKindOfClass:NSNumber.class];
        BOOL trusted = locked || (hasVotes && DANumberInteger(bestThumb[@"votes"], -1) >= 0);
        BOOL isOriginal = DANumberBool(bestThumb[@"original"]);
        id rawTimestamp = bestThumb[@"timestamp"];
        if (trusted && !isOriginal && [rawTimestamp isKindOfClass:NSNumber.class]) {
            double ts = [(NSNumber *)rawTimestamp doubleValue];
            if (isfinite(ts) && ts >= 0.0) resolvedTimestamp = (NSNumber *)rawTimestamp;
        }
    }

    return [[DABrandingRecord alloc] initWithVideoID:validID
                                               title:resolvedTitle
                                  thumbnailTimestamp:resolvedTimestamp];
}

static void DAInitClientLocked(void) {
    if (DAStore != nil) return;
    NSDictionary *stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:DABrandingStoreKey];
    DAStore = [stored isKindOfClass:NSDictionary.class]
        ? [stored mutableCopy] : [NSMutableDictionary dictionary];
    DAImageCache = [NSCache new];
    DAImageCache.countLimit = 160;
    DAThumbNegativeUntil = [NSMutableDictionary dictionary];
    DABrandingWaiters = [NSMutableDictionary dictionary];
    DABrandingTasks = [NSMutableDictionary dictionary];
    DAPendingVideoIDs = [NSMutableArray array];
    DAThumbWaiters = [NSMutableDictionary dictionary];
    DAThumbTasks = [NSMutableDictionary dictionary];

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 10.0;
    cfg.timeoutIntervalForResource = 15.0;
    cfg.HTTPMaximumConnectionsPerHost = 4;
    DASession = [NSURLSession sessionWithConfiguration:cfg];
}

static void DAEvictStoreLocked(void) {
    if (DAStore.count <= DAStoreLimit) return;
    NSArray<NSString *> *sorted = [DAStore.allKeys sortedArrayUsingComparator:
        ^NSComparisonResult(NSString *a, NSString *b) {
            double ta = [DAStore[a][@"a"] doubleValue];
            double tb = [DAStore[b][@"a"] doubleValue];
            if (ta < tb) return NSOrderedAscending;
            if (ta > tb) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    NSUInteger drop = DAStore.count - (DAStoreLimit * 3 / 4);
    if (drop > sorted.count) drop = sorted.count;
    for (NSUInteger i = 0; i < drop; i++) {
        [DAStore removeObjectForKey:sorted[i]];
    }
}

static void DASchedulePersistLocked(void) {
    if (DAPersistScheduled) return;
    DAPersistScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // Serialize with Clear without holding DAClientLock across defaults notifications.
        @synchronized (DABrandingRecord.class) {
            os_unfair_lock_lock(&DAClientLock);
            DAPersistScheduled = NO;
            DAEvictStoreLocked();
            NSDictionary *snapshot = [DAStore copy];
            os_unfair_lock_unlock(&DAClientLock);
            if (snapshot.count) {
                [NSUserDefaults.standardUserDefaults setObject:snapshot forKey:DABrandingStoreKey];
            }
        }
    });
}

static DABrandingRecord *DAFreshRecordLocked(NSString *videoID) {
    NSDictionary *entry = DAStore[videoID];
    if (![entry isKindOfClass:NSDictionary.class]) return nil;
    if ([entry[@"v"] integerValue] != DAStoreVersion) {
        [DAStore removeObjectForKey:videoID];
        return nil;
    }
    double added = [entry[@"a"] doubleValue];
    double age = NSDate.date.timeIntervalSince1970 - added;
    BOOL positive = (entry[@"ti"] != nil || entry[@"t"] != nil);
    NSTimeInterval ttl = positive ? DAPositiveTTL : DANegativeTTL;
    if (age < 0.0 || age > ttl) {
        [DAStore removeObjectForKey:videoID];
        return nil;
    }
    NSString *title = [entry[@"ti"] isKindOfClass:NSString.class] ? entry[@"ti"] : nil;
    NSNumber *ts = [entry[@"t"] isKindOfClass:NSNumber.class] ? entry[@"t"] : nil;
    return [[DABrandingRecord alloc] initWithVideoID:videoID title:title thumbnailTimestamp:ts];
}

DABrandingRecord *DACachedBrandingForVideoID(NSString *videoID) {
    NSString *validID = DAValidateVideoID(videoID);
    if (!validID) return nil;
    os_unfair_lock_lock(&DAClientLock);
    DAInitClientLocked();
    DABrandingRecord *record = DAFreshRecordLocked(validID);
    os_unfair_lock_unlock(&DAClientLock);
    return record;
}

UIImage *DACachedThumbnailForVideoID(NSString *videoID) {
    NSString *validID = DAValidateVideoID(videoID);
    if (!validID) return nil;
    os_unfair_lock_lock(&DAClientLock);
    DAInitClientLocked();
    UIImage *image = [DAImageCache objectForKey:validID];
    os_unfair_lock_unlock(&DAClientLock);
    return image;
}

static BOOL DAClaimRateSlotLocked(NSTimeInterval *retryAfterOut) {
    if (retryAfterOut) *retryAfterOut = 0.0;
    if (DAActiveBrandingRequests >= DAMaxConcurrent) return NO;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - DAWindowStart >= DARateWindowSeconds) {
        DAWindowStart = now;
        DAWindowCount = 0;
    }
    if (DAWindowCount >= DARequestsPerWindow) {
        if (retryAfterOut) {
            NSTimeInterval remaining = DARateWindowSeconds - (now - DAWindowStart);
            *retryAfterOut = remaining > 0.0 ? remaining + 0.05 : 0.05;
        }
        return NO;
    }
    DAWindowCount++;
    DAActiveBrandingRequests++;
    return YES;
}

static void DASchedulePumpRetryLocked(NSTimeInterval delaySeconds) {
    if (DAPumpRetryScheduled) return;
    DAPumpRetryScheduled = YES;
    int64_t ns = (int64_t)(fmax(delaySeconds, 0.05) * (double)NSEC_PER_SEC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ns),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        os_unfair_lock_lock(&DAClientLock);
        DAPumpRetryScheduled = NO;
        os_unfair_lock_unlock(&DAClientLock);
        DAPumpQueue();
    });
}

static void DADispatchBrandingWaiters(NSArray<DABrandingCompletion> *waiters, uint64_t epoch,
                                      DABrandingRecord *record, BOOL networkError) {
    if (waiters.count == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (DABrandingCompletion cb in waiters) {
            os_unfair_lock_lock(&DAClientLock);
            BOOL current = epoch == DACacheEpoch;
            os_unfair_lock_unlock(&DAClientLock);
            if (!current) return;
            cb(record, networkError);
        }
    });
}

static void DAStartBrandingFetch(NSString *videoID, uint64_t epoch) {
    os_unfair_lock_lock(&DAClientLock);
    NSString *base = DABrandingBaseURL;
    NSURLSession *session = DASession;
    os_unfair_lock_unlock(&DAClientLock);

    NSURLComponents *components = [NSURLComponents componentsWithString:base];
    components.queryItems = @[ [NSURLQueryItem queryItemWithName:@"videoID" value:videoID] ];
    NSURL *url = components.URL;
    if (!url) {
        os_unfair_lock_lock(&DAClientLock);
        if (epoch != DACacheEpoch) {
            os_unfair_lock_unlock(&DAClientLock);
            return;
        }
        NSArray<DABrandingCompletion> *waiters = [DABrandingWaiters[videoID] copy];
        [DABrandingWaiters removeObjectForKey:videoID];
        if (DAActiveBrandingRequests > 0) DAActiveBrandingRequests--;
        os_unfair_lock_unlock(&DAClientLock);
        DADispatchBrandingWaiters(waiters, epoch, nil, YES);
        DAPumpQueue();
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 10.0;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"DeArrow-iOS" forHTTPHeaderField:@"User-Agent"];

    __block NSURLSessionDataTask *task = nil;
    task = [session
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
              NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class]
                  ? (NSHTTPURLResponse *)response : nil;
              BOOL networkError = NO;
              DABrandingRecord *record = nil;

              if (error != nil || http == nil) {
                  networkError = YES;
              } else if (http.statusCode == 404) {
                  record = [[DABrandingRecord alloc] initWithVideoID:videoID
                                                               title:nil
                                                  thumbnailTimestamp:nil];
              } else if (http.statusCode == 200 && data.length > 0) {
                  id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                  record = DAParseBrandingJSON(videoID, json)
                      ?: [[DABrandingRecord alloc] initWithVideoID:videoID
                                                             title:nil
                                                thumbnailTimestamp:nil];
              } else {
                  networkError = YES;
              }

              os_unfair_lock_lock(&DAClientLock);
              if (epoch != DACacheEpoch || DABrandingTasks[videoID] != task) {
                  os_unfair_lock_unlock(&DAClientLock);
                  return;
              }
              [DABrandingTasks removeObjectForKey:videoID];
              NSArray<DABrandingCompletion> *waiters = [DABrandingWaiters[videoID] copy];
              [DABrandingWaiters removeObjectForKey:videoID];
              if (DAActiveBrandingRequests > 0) DAActiveBrandingRequests--;
              if (!networkError && record != nil) {
                  NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:4];
                  entry[@"v"] = @(DAStoreVersion);
                  entry[@"a"] = @(NSDate.date.timeIntervalSince1970);
                  if (record.title.length > 0) entry[@"ti"] = record.title;
                  if (record.thumbnailTimestamp != nil) entry[@"t"] = record.thumbnailTimestamp;
                  DAStore[videoID] = entry;
                  DASchedulePersistLocked();
              }
              os_unfair_lock_unlock(&DAClientLock);

              DADispatchBrandingWaiters(waiters, epoch, record, networkError);
              DAPumpQueue();
          }];

    os_unfair_lock_lock(&DAClientLock);
    if (epoch != DACacheEpoch) {
        os_unfair_lock_unlock(&DAClientLock);
        return;
    }
    DABrandingTasks[videoID] = task;
    os_unfair_lock_unlock(&DAClientLock);
    [task resume];
}

static void DAPumpQueue(void) {
    while (YES) {
        NSString *nextID = nil;
        uint64_t epoch = 0;
        os_unfair_lock_lock(&DAClientLock);
        while (DAPendingVideoIDs.count > 0 && nextID == nil) {
            NSString *candidate = DAPendingVideoIDs.firstObject;
            [DAPendingVideoIDs removeObjectAtIndex:0];
            DABrandingRecord *fresh = DAFreshRecordLocked(candidate);
            if (fresh != nil) {
                NSArray<DABrandingCompletion> *waiters = [DABrandingWaiters[candidate] copy];
                [DABrandingWaiters removeObjectForKey:candidate];
                uint64_t acceptedEpoch = DACacheEpoch;
                os_unfair_lock_unlock(&DAClientLock);
                DADispatchBrandingWaiters(waiters, acceptedEpoch, fresh, NO);
                os_unfair_lock_lock(&DAClientLock);
                continue;
            }
            if (DABrandingTasks[candidate] != nil) continue;
            NSTimeInterval retryAfter = 0.0;
            if (!DAClaimRateSlotLocked(&retryAfter)) {
                [DAPendingVideoIDs insertObject:candidate atIndex:0];
                if (retryAfter > 0.0) DASchedulePumpRetryLocked(retryAfter);
                break;
            }
            nextID = candidate;
            epoch = DACacheEpoch;
        }
        os_unfair_lock_unlock(&DAClientLock);
        if (!nextID) return;
        DAStartBrandingFetch(nextID, epoch);
    }
}

void DARequestBrandingForVideoID(NSString *videoID,
                                 void (^completion)(DABrandingRecord *record, BOOL networkError)) {
    NSString *validID = DAValidateVideoID(videoID);
    if (!validID) return;

    DABrandingRecord *cached = nil;
    BOOL shouldPump = NO;

    os_unfair_lock_lock(&DAClientLock);
    DAInitClientLocked();
    uint64_t epoch = DACacheEpoch;
    cached = DAFreshRecordLocked(validID);
    if (!cached) {
        NSMutableArray<DABrandingCompletion> *waiters = DABrandingWaiters[validID];
        BOOL alreadyTracked = (waiters != nil);
        if (!waiters) {
            waiters = [NSMutableArray array];
            DABrandingWaiters[validID] = waiters;
        }
        if (completion) [waiters addObject:[completion copy]];
        if (!alreadyTracked && DABrandingTasks[validID] == nil) {
            if (DAPendingVideoIDs.count >= DAPendingLimit) {
                NSString *evicted = DAPendingVideoIDs.firstObject;
                [DAPendingVideoIDs removeObjectAtIndex:0];
                if (evicted && DABrandingTasks[evicted] == nil) {
                    [DABrandingWaiters removeObjectForKey:evicted];
                }
            }
            [DAPendingVideoIDs addObject:validID];
            shouldPump = YES;
        }
    }
    os_unfair_lock_unlock(&DAClientLock);

    if (cached) {
        if (completion) {
            DADispatchBrandingWaiters(@[completion], epoch, cached, NO);
        }
        return;
    }
    if (shouldPump) DAPumpQueue();
}

static UIImage *DADecodeImageData(NSData *data) {
    if (data.length == 0) return nil;
    UIImage *img = [UIImage imageWithData:data];
    if (img) return img;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    CGImageRef cgImage = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    UIImage *decoded = cgImage ? [UIImage imageWithCGImage:cgImage] : nil;
    if (cgImage) CGImageRelease(cgImage);
    CFRelease(source);
    return decoded;
}

void DARequestThumbnailForVideoID(NSString *videoID, double timestamp,
                                  void (^completion)(UIImage *image)) {
    NSString *validID = DAValidateVideoID(videoID);
    if (!validID || !isfinite(timestamp) || timestamp < 0.0) return;

    UIImage *cached = nil;
    BOOL skipNegative = NO;
    BOOL startFetch = NO;
    NSURLSession *session = nil;
    uint64_t epoch = 0;

    os_unfair_lock_lock(&DAClientLock);
    DAInitClientLocked();
    if (![DAStore[validID][@"t"] isEqual:@(timestamp)]) {
        os_unfair_lock_unlock(&DAClientLock);
        return;
    }
    cached = [DAImageCache objectForKey:validID];
    if (!cached) {
        NSNumber *negUntil = DAThumbNegativeUntil[validID];
        if (negUntil && negUntil.doubleValue > NSDate.date.timeIntervalSince1970) {
            skipNegative = YES;
        } else {
            if (negUntil) [DAThumbNegativeUntil removeObjectForKey:validID];
            NSMutableArray<DAThumbnailCompletion> *waiters = DAThumbWaiters[validID];
            if (!waiters) {
                waiters = [NSMutableArray array];
                DAThumbWaiters[validID] = waiters;
                startFetch = YES;
            }
            if (completion) [waiters addObject:[completion copy]];
            session = DASession;
            epoch = DACacheEpoch;
        }
    }
    os_unfair_lock_unlock(&DAClientLock);

    if (cached) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
        return;
    }
    if (skipNegative) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        return;
    }
    if (!startFetch) return;

    NSURLComponents *components = [NSURLComponents componentsWithString:DAThumbnailBaseURL];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"videoID" value:validID],
        [NSURLQueryItem queryItemWithName:@"time"
                                    value:[NSString stringWithFormat:@"%.3f", timestamp]],
    ];
    NSURL *url = components.URL;
    if (!url) {
        os_unfair_lock_lock(&DAClientLock);
        if (epoch != DACacheEpoch) {
            os_unfair_lock_unlock(&DAClientLock);
            return;
        }
        NSArray<DAThumbnailCompletion> *waiters = [DAThumbWaiters[validID] copy];
        [DAThumbWaiters removeObjectForKey:validID];
        os_unfair_lock_unlock(&DAClientLock);
        dispatch_async(dispatch_get_main_queue(), ^{
            for (DAThumbnailCompletion cb in waiters) cb(nil);
        });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 15.0;
    [request setValue:@"image/*" forHTTPHeaderField:@"Accept"];
    [request setValue:@"DeArrow-iOS" forHTTPHeaderField:@"User-Agent"];

    __block NSURLSessionDataTask *task = nil;
    task = [session
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
              NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class]
                  ? (NSHTTPURLResponse *)response : nil;
              UIImage *decoded = (error == nil && http.statusCode == 200 && data.length > 0)
                  ? DADecodeImageData(data) : nil;
              BOOL markNegative = (error == nil && http != nil &&
                                   (http.statusCode == 404 || (http.statusCode == 200 && decoded == nil)));

              os_unfair_lock_lock(&DAClientLock);
              if (epoch != DACacheEpoch || DAThumbTasks[validID] != task) {
                  os_unfair_lock_unlock(&DAClientLock);
                  return;
              }
              [DAThumbTasks removeObjectForKey:validID];
              NSArray<DAThumbnailCompletion> *waiters = [DAThumbWaiters[validID] copy];
              [DAThumbWaiters removeObjectForKey:validID];
              if (decoded) {
                  [DAImageCache setObject:decoded forKey:validID];
              } else if (markNegative) {
                  DAThumbNegativeUntil[validID] =
                      @(NSDate.date.timeIntervalSince1970 + DAThumbNegativeTTL);
              }
              os_unfair_lock_unlock(&DAClientLock);

              dispatch_async(dispatch_get_main_queue(), ^{
                  for (DAThumbnailCompletion cb in waiters) cb(decoded);
              });
          }];

    os_unfair_lock_lock(&DAClientLock);
    if (epoch != DACacheEpoch) {
        os_unfair_lock_unlock(&DAClientLock);
        return;
    }
    DAThumbTasks[validID] = task;
    os_unfair_lock_unlock(&DAClientLock);
    [task resume];
}

NSUInteger DACachedEntryCount(void) {
    os_unfair_lock_lock(&DAClientLock);
    DAInitClientLocked();
    NSUInteger count = DAStore.count;
    os_unfair_lock_unlock(&DAClientLock);
    return count;
}

NSUInteger DAClearAllCaches(void) {
    @synchronized (DABrandingRecord.class) {
        os_unfair_lock_lock(&DAClientLock);
        DAInitClientLocked();
        DACacheEpoch++;
        NSUInteger removed = DAStore.count;
        for (NSURLSessionDataTask *task in DABrandingTasks.allValues) [task cancel];
        for (NSURLSessionDataTask *task in DAThumbTasks.allValues) [task cancel];
        [DABrandingTasks removeAllObjects];
        [DABrandingWaiters removeAllObjects];
        [DAPendingVideoIDs removeAllObjects];
        [DAThumbTasks removeAllObjects];
        [DAThumbWaiters removeAllObjects];
        [DAThumbNegativeUntil removeAllObjects];
        [DAStore removeAllObjects];
        [DAImageCache removeAllObjects];
        DAActiveBrandingRequests = 0;
        os_unfair_lock_unlock(&DAClientLock);

        [NSUserDefaults.standardUserDefaults removeObjectForKey:DABrandingStoreKey];
        return removed;
    }
}
