#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const DAEnabledKey;
extern NSString *const DAReplaceTitlesKey;
extern NSString *const DAReplaceThumbnailsKey;
extern NSString *const DAPreferencesDidChangeNotification;

void DARegisterDefaultPreferences(void);
BOOL DAIsEnabled(void);
BOOL DAReplacingTitles(void);
BOOL DAReplacingThumbnails(void);
void DASetEnabled(BOOL enabled);
void DASetReplaceTitles(BOOL enabled);
void DASetReplaceThumbnails(BOOL enabled);

BOOL DAMethodMatches(Class _Nullable cls, SEL selector, const char *expectedTypes, BOOL isInstance);
BOOL DAReplaceMethod(Class _Nullable cls, SEL selector, const char *expectedTypes, BOOL isInstance,
                     IMP replacement, IMP _Nullable *_Nullable originalOut);

@interface DABrandingRecord : NSObject
@property (nonatomic, copy, readonly) NSString *videoID;
@property (nonatomic, copy, readonly, nullable) NSString *title;
@property (nonatomic, strong, readonly, nullable) NSNumber *thumbnailTimestamp;
- (instancetype)initWithVideoID:(NSString *)videoID
                          title:(nullable NSString *)title
             thumbnailTimestamp:(nullable NSNumber *)thumbnailTimestamp;
@end

NSString *_Nullable DAExtractVideoIDFromURLString(NSString *_Nullable urlString);
NSString *_Nullable DAValidateVideoID(NSString *_Nullable candidate);
DABrandingRecord *_Nullable DAParseBrandingJSON(NSString *videoID, id _Nullable json);

DABrandingRecord *_Nullable DACachedBrandingForVideoID(NSString *videoID);
UIImage *_Nullable DACachedThumbnailForVideoID(NSString *videoID);
void DARequestBrandingForVideoID(NSString *videoID,
                                 void (^completion)(DABrandingRecord *_Nullable record, BOOL networkError));
void DARequestThumbnailForVideoID(NSString *videoID, double timestamp,
                                  void (^completion)(UIImage *_Nullable image));
NSUInteger DACachedEntryCount(void);
NSUInteger DAClearAllCaches(void);

BOOL DAInstallHooks(void);
BOOL DAInstallSettings(void);
void DARefreshActiveNodes(void);

#ifdef DEARROW_DISABLE_AUTO_START
void DASetRateLimitForTesting(NSUInteger requestsPerWindow, NSTimeInterval windowSeconds,
                              NSString *_Nullable brandingBaseURL);
#endif

NS_ASSUME_NONNULL_END
