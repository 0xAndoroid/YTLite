#import "DAInternal.h"

#import <stdatomic.h>

static NSString *const DAEnabledKey = @"DeArrowEnabled";
NSString *const DAReplaceTitlesKey = @"DeArrowReplaceTitles";
NSString *const DAReplaceThumbnailsKey = @"DeArrowReplaceThumbnails";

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

static BOOL DAReadCachedBool(atomic_int *slot) {
    int cached = atomic_load(slot);
    if (cached >= 0) return cached != 0;
    DAReloadPreferenceCaches();
    return atomic_load(slot) != 0;
}

static void DASetBoolPreference(NSString *key, BOOL enabled) {
    DARegisterDefaultPreferences();
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:key];
    DAReloadPreferenceCaches();
    DARefreshActiveNodes();
}

BOOL DAIsEnabled(void) {
    return DAReadCachedBool(&DAEnabledCache);
}

BOOL DAReplacingTitles(void) {
    return DAIsEnabled() && DAReadCachedBool(&DATitlesCache);
}

BOOL DAReplacingThumbnails(void) {
    return DAIsEnabled() && DAReadCachedBool(&DAThumbsCache);
}

void DASetEnabled(BOOL enabled) {
    DASetBoolPreference(DAEnabledKey, enabled);
}

void DASetReplaceTitles(BOOL enabled) {
    DASetBoolPreference(DAReplaceTitlesKey, enabled);
}

void DASetReplaceThumbnails(BOOL enabled) {
    DASetBoolPreference(DAReplaceThumbnailsKey, enabled);
}

static Method DAMatchedMethod(Class cls, SEL selector, const char *expectedTypes, BOOL isInstance) {
    if (!cls || !selector || !expectedTypes) return NULL;
    Method method = isInstance ? class_getInstanceMethod(cls, selector)
                               : class_getClassMethod(cls, selector);
    if (!method) return NULL;
    const char *actual = method_getTypeEncoding(method);
    return (actual != NULL && strcmp(actual, expectedTypes) == 0) ? method : NULL;
}

BOOL DAMethodMatches(Class cls, SEL selector, const char *expectedTypes, BOOL isInstance) {
    return DAMatchedMethod(cls, selector, expectedTypes, isInstance) != NULL;
}

BOOL DAReplaceMethod(Class cls, SEL selector, const char *expectedTypes, BOOL isInstance,
                     IMP replacement, IMP *originalOut) {
    if (!replacement) return NO;
    Method method = DAMatchedMethod(cls, selector, expectedTypes, isInstance);
    if (!method) return NO;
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
