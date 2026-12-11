#import "DAInternal.h"

#import <stdatomic.h>

NSString *const DAEnabledKey = @"DeArrowEnabled";
NSString *const DAReplaceTitlesKey = @"DeArrowReplaceTitles";
NSString *const DAReplaceThumbnailsKey = @"DeArrowReplaceThumbnails";
NSString *const DAPreferencesDidChangeNotification = @"ee.andrew.youtube.dearrow.preferencesChanged";

static atomic_int DAEnabledCache = -1;
static atomic_int DATitlesCache = -1;
static atomic_int DAThumbsCache = -1;

void DARegisterDefaultPreferences(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [NSUserDefaults.standardUserDefaults registerDefaults:@{
            DAEnabledKey : @YES,
            DAReplaceTitlesKey : @YES,
            DAReplaceThumbnailsKey : @YES,
        }];
    });
}

static void DAReloadPreferenceCaches(void) {
    DARegisterDefaultPreferences();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    atomic_store(&DAEnabledCache, [defaults boolForKey:DAEnabledKey] ? 1 : 0);
    atomic_store(&DATitlesCache, [defaults boolForKey:DAReplaceTitlesKey] ? 1 : 0);
    atomic_store(&DAThumbsCache, [defaults boolForKey:DAReplaceThumbnailsKey] ? 1 : 0);
}

static void DAPostPreferencesChanged(void) {
    DAReloadPreferenceCaches();
    void (^notify)(void) = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:DAPreferencesDidChangeNotification
                                                          object:nil];
        DARefreshActiveNodes();
    };
    if (NSThread.isMainThread) notify();
    else dispatch_async(dispatch_get_main_queue(), notify);
}

BOOL DAIsEnabled(void) {
    int cached = atomic_load(&DAEnabledCache);
    if (cached >= 0) return cached != 0;
    DAReloadPreferenceCaches();
    return atomic_load(&DAEnabledCache) != 0;
}

BOOL DAReplacingTitles(void) {
    if (!DAIsEnabled()) return NO;
    int cached = atomic_load(&DATitlesCache);
    if (cached >= 0) return cached != 0;
    DAReloadPreferenceCaches();
    return atomic_load(&DATitlesCache) != 0;
}

BOOL DAReplacingThumbnails(void) {
    if (!DAIsEnabled()) return NO;
    int cached = atomic_load(&DAThumbsCache);
    if (cached >= 0) return cached != 0;
    DAReloadPreferenceCaches();
    return atomic_load(&DAThumbsCache) != 0;
}

void DASetEnabled(BOOL enabled) {
    DARegisterDefaultPreferences();
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:DAEnabledKey];
    DAPostPreferencesChanged();
}

void DASetReplaceTitles(BOOL enabled) {
    DARegisterDefaultPreferences();
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:DAReplaceTitlesKey];
    DAPostPreferencesChanged();
}

void DASetReplaceThumbnails(BOOL enabled) {
    DARegisterDefaultPreferences();
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:DAReplaceThumbnailsKey];
    DAPostPreferencesChanged();
}

BOOL DAMethodMatches(Class cls, SEL selector, const char *expectedTypes, BOOL isInstance) {
    if (!cls || !selector || !expectedTypes) return NO;
    Method method = isInstance ? class_getInstanceMethod(cls, selector)
                               : class_getClassMethod(cls, selector);
    if (!method) return NO;
    const char *actual = method_getTypeEncoding(method);
    return actual != NULL && strcmp(actual, expectedTypes) == 0;
}

BOOL DAReplaceMethod(Class cls, SEL selector, const char *expectedTypes, BOOL isInstance,
                     IMP replacement, IMP *originalOut) {
    if (!DAMethodMatches(cls, selector, expectedTypes, isInstance) || !replacement) return NO;
    Method method = isInstance ? class_getInstanceMethod(cls, selector)
                               : class_getClassMethod(cls, selector);
    if (originalOut) *originalOut = method_getImplementation(method);
    Class owner = isInstance ? cls : object_getClass(cls);
    // Override on target class only; superclasses and sibling subclasses keep their original IMP.
    if (!class_addMethod(owner, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
    return YES;
}

#ifndef DEARROW_DISABLE_AUTO_START
__attribute__((constructor)) static void DAStart(void) {
    DARegisterDefaultPreferences();
    DAReloadPreferenceCaches();
    DAInstallSettings();
    DAInstallHooks();
}
#endif
