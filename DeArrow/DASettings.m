#import "DAInternal.h"

// Native YouTube Settings integration via YouGroupSettings (+[YTSettingsGroupData tweaks]),
// matching HackerTube/HKTSettings.m. Appears under Settings -> Tweaks -> DeArrow.
@protocol DASettingsGroupData
- (NSArray<NSNumber *> *)orderedCategories;
- (NSUInteger)type;
@end

@protocol DASettingsSectionItemManager
- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry;
@end

@protocol DASettingsDataDelegate
- (void)setSectionItems:(NSMutableArray *)items
            forCategory:(NSUInteger)category
                  title:(NSString *)title
                   icon:(id)icon
       titleDescription:(NSString *)titleDescription
           headerHidden:(BOOL)headerHidden;
@end

@protocol DASettingsSectionItem
+ (id)switchItemWithTitle:(NSString *)title
         titleDescription:(NSString *)titleDescription
  accessibilityIdentifier:(NSString *)identifier
                 switchOn:(BOOL)on
              switchBlock:(BOOL (^)(id cell, BOOL on))block
            settingItemId:(int)itemID;
+ (id)itemWithTitle:(NSString *)title
           titleDescription:(NSString *)titleDescription
    accessibilityIdentifier:(NSString *)identifier
            detailTextBlock:(NSString * (^)(void))detailBlock
                selectBlock:(BOOL (^)(id cell, NSUInteger sectionIndex))selectBlock;
@end

@protocol DAYouGroupSettings
+ (NSMutableArray<NSNumber *> *)tweaks;
@end

// 'darr' — unique category ID unused by YouTube or any bundled tweak.
static const NSUInteger DASettingsCategory = 0x64617272;
static const NSUInteger DAAccountGroup = 1;

static IMP OriginalOrderedCategories;
static IMP OriginalUpdateSection;

static NSArray<NSNumber *> *HookedOrderedCategories(id self, SEL _cmd) {
    Class groups = [self class];
    if ([groups respondsToSelector:@selector(tweaks)]) {
        NSMutableArray<NSNumber *> *tweaks = [(Class<DAYouGroupSettings>)groups tweaks];
        if ([tweaks isKindOfClass:NSMutableArray.class] &&
            ![tweaks containsObject:@(DASettingsCategory)]) {
            [tweaks addObject:@(DASettingsCategory)];
        }
        return ((NSArray *(*)(id, SEL))OriginalOrderedCategories)(self, _cmd);
    }
    NSArray<NSNumber *> *categories =
        ((NSArray *(*)(id, SEL))OriginalOrderedCategories)(self, _cmd);
    if ([(id<DASettingsGroupData>)self type] != DAAccountGroup ||
        ![categories isKindOfClass:NSArray.class]) {
        return categories;
    }
    return [@[ @(DASettingsCategory) ] arrayByAddingObjectsFromArray:categories];
}

static void HookedUpdateSection(id self, SEL _cmd, NSUInteger category, id entry) {
    if (category != DASettingsCategory) {
        ((void (*)(id, SEL, NSUInteger, id))OriginalUpdateSection)(self, _cmd, category, entry);
        return;
    }
    Ivar ivar = class_getInstanceVariable([self class], "_dataDelegate");
    if (!ivar) return;
    id<DASettingsDataDelegate> delegate = object_getIvar(self, ivar);
    if (![(id)delegate respondsToSelector:@selector(setSectionItems:forCategory:title:icon:titleDescription:headerHidden:)]) {
        return;
    }

    Class<DASettingsSectionItem> items = NSClassFromString(@"YTSettingsSectionItem");
    if (!items) return;

    NSMutableArray *rows = [NSMutableArray array];

    id enableToggle = [items
        switchItemWithTitle:@"Enable DeArrow"
           titleDescription:@"Replace clickbait titles and thumbnails with community submissions from DeArrow."
    accessibilityIdentifier:@"dearrow.enabled"
                   switchOn:DAIsEnabled()
                switchBlock:^BOOL(id cell, BOOL on) {
                    (void)cell;
                    DASetEnabled(on);
                    return YES;
                }
              settingItemId:0];
    if (enableToggle) [rows addObject:enableToggle];

    id titleToggle = [items
        switchItemWithTitle:@"Replace titles"
           titleDescription:@"Use community-submitted titles from DeArrow. Videos without a submission keep their original title."
    accessibilityIdentifier:@"dearrow.titles"
                   switchOn:[NSUserDefaults.standardUserDefaults boolForKey:DAReplaceTitlesKey]
                switchBlock:^BOOL(id cell, BOOL on) {
                    (void)cell;
                    DASetReplaceTitles(on);
                    return YES;
                }
              settingItemId:0];
    if (titleToggle) [rows addObject:titleToggle];

    id thumbToggle = [items
        switchItemWithTitle:@"Replace thumbnails"
           titleDescription:@"Use community-submitted thumbnail frames from DeArrow. Videos without a submission keep their original thumbnail."
    accessibilityIdentifier:@"dearrow.thumbnails"
                   switchOn:[NSUserDefaults.standardUserDefaults boolForKey:DAReplaceThumbnailsKey]
                switchBlock:^BOOL(id cell, BOOL on) {
                    (void)cell;
                    DASetReplaceThumbnails(on);
                    return YES;
                }
              settingItemId:0];
    if (thumbToggle) [rows addObject:thumbToggle];

    if ([(Class)items respondsToSelector:@selector(itemWithTitle:titleDescription:accessibilityIdentifier:detailTextBlock:selectBlock:)]) {
        id clearCache = [items
            itemWithTitle:@"Clear DeArrow cache"
         titleDescription:@"Remove cached DeArrow titles and thumbnails so videos are fetched fresh."
  accessibilityIdentifier:@"dearrow.clear-cache"
          detailTextBlock:^NSString *(void) {
              NSUInteger count = DACachedEntryCount();
              return count == 0 ? @"Empty" : [NSString stringWithFormat:@"%lu", (unsigned long)count];
          }
              selectBlock:^BOOL(id cell, NSUInteger sectionIndex) {
                  (void)cell;
                  (void)sectionIndex;
                  DAClearAllCaches();
                  return YES;
              }];
        if (clearCache) [rows addObject:clearCache];
    }

    if (rows.count == 0) return;
    [delegate setSectionItems:rows
                  forCategory:DASettingsCategory
                        title:@"DeArrow"
                         icon:nil
             titleDescription:nil
                 headerHidden:NO];
}

BOOL DAInstallSettings(void) {
    Class groups = NSClassFromString(@"YTSettingsGroupData");
    Class manager = NSClassFromString(@"YTSettingsSectionItemManager");
    Class sectionItem = NSClassFromString(@"YTSettingsSectionItem");
    if (!groups || !manager || !sectionItem) return NO;

    Ivar delegateIvar = class_getInstanceVariable(manager, "_dataDelegate");
    if (!delegateIvar || ivar_getTypeEncoding(delegateIvar)[0] != '@') return NO;

    if (!DAMethodMatches(sectionItem,
                         @selector(switchItemWithTitle:titleDescription:accessibilityIdentifier:switchOn:switchBlock:settingItemId:),
                         "@56@0:8@16@24@32B40@?44i52", NO) ||
        !DAMethodMatches(groups, @selector(type), "Q16@0:8", YES) ||
        !DAMethodMatches(groups, @selector(orderedCategories), "@16@0:8", YES) ||
        !DAMethodMatches(manager, @selector(updateSectionForCategory:withEntry:),
                         "v32@0:8Q16@24", YES)) {
        return NO;
    }

    BOOL ok = YES;
    ok &= DAReplaceMethod(groups, @selector(orderedCategories), "@16@0:8", YES,
                          (IMP)HookedOrderedCategories, &OriginalOrderedCategories);
    ok &= DAReplaceMethod(manager, @selector(updateSectionForCategory:withEntry:),
                          "v32@0:8Q16@24", YES,
                          (IMP)HookedUpdateSection, &OriginalUpdateSection);
    return ok;
}
