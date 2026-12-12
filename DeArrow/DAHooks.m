// SPDX-License-Identifier: MIT
// Elements hook targets (ELMImageNode / ELMTextNode) adapted from itzzace/ytkace
// (Tweak/Features/SponsorBlock/DeArrow.mm, MIT License, Copyright (c) 2026 YTKACE contributors).

#import "DAInternal.h"

#import <os/lock.h>

typedef NS_ENUM(NSUInteger, DATitleBinding) {
    DATitleBound,
    DAWaitingForTitle,
    DAWaitingForVideoID,
};

@interface DAImageNodeState : NSObject
@property (nonatomic, copy, nullable) NSString *videoID;
@property (nonatomic, weak, nullable) id card;
@property (nonatomic, weak, nullable) id titleNode;
@property (nonatomic, copy, nullable) NSString *boundTitle;
@property (nonatomic) DATitleBinding titleBinding;
@property (nonatomic, strong, nullable) UIImage *originalImage;
@property (nonatomic, strong, nullable) UIImage *replacementImage;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL applyingReplacement;
@end

@implementation DAImageNodeState
@end

@interface DATitleNodeState : NSObject
@property (nonatomic, copy, nullable) NSString *videoID;
@property (nonatomic, copy, nullable) NSAttributedString *originalAttributedText;
@property (nonatomic, strong, nullable) NSAttributedString *appliedText;
@property (nonatomic) BOOL cardTitle;
@property (nonatomic) BOOL applyingReplacement;
@end

@implementation DATitleNodeState
@end

static const void *DAImageStateKey = &DAImageStateKey;
static const void *DATitleStateKey = &DATitleStateKey;
static const void *DACardImageKey = &DACardImageKey;

static os_unfair_lock DAHookLock = OS_UNFAIR_LOCK_INIT;
static Class DAELMImageNodeClass;
static Class DAELMTextNodeClass;
static Class DAELMCellNodeClass;

static NSHashTable *DAActiveImageNodes;
static NSHashTable *DAActiveTitleNodes;
static NSMutableDictionary<NSString *, NSString *> *DAOriginalTitleByVideoID;
static NSMutableArray<NSString *> *DAOriginalTitleOrder;
static NSString *DAActivePlayerVideoID;

static IMP OriginalDownloadImage;
static IMP OriginalCachedImage;
static IMP OriginalImageDidEnterVisible;
static IMP OriginalASSetImage;
static IMP OriginalTextApplyProperties;
static IMP OriginalPlayerContentVideoID;
static IMP OriginalWatchContentVideoID;
static IMP OriginalFormattedLabelSetText;

static void DAInitHookState(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        DAActiveImageNodes = [NSHashTable weakObjectsHashTable];
        DAActiveTitleNodes = [NSHashTable weakObjectsHashTable];
        DAOriginalTitleByVideoID = [NSMutableDictionary dictionary];
        DAOriginalTitleOrder = [NSMutableArray array];
    });
}

static id DASendObject(id object, SEL selector) {
    if (!object || !selector) return nil;
    if (![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static NSString *DAURLString(id value) {
    if ([value isKindOfClass:NSURL.class]) return ((NSURL *)value).absoluteString;
    if ([value isKindOfClass:NSString.class]) return (NSString *)value;
    id resolved = DASendObject(value, @selector(absoluteString));
    return [resolved isKindOfClass:NSString.class] ? (NSString *)resolved : nil;
}

static DAImageNodeState *DAImageStateForNode(id node, BOOL create) {
    if (!node) return nil;
    os_unfair_lock_lock(&DAHookLock);
    DAImageNodeState *state = objc_getAssociatedObject(node, DAImageStateKey);
    if (!state && create) {
        state = [DAImageNodeState new];
        objc_setAssociatedObject(node, DAImageStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [DAActiveImageNodes addObject:node];
    }
    os_unfair_lock_unlock(&DAHookLock);
    return state;
}

static DATitleNodeState *DATitleStateForNode(id node, BOOL create) {
    if (!node) return nil;
    os_unfair_lock_lock(&DAHookLock);
    DATitleNodeState *state = objc_getAssociatedObject(node, DATitleStateKey);
    if (!state && create) {
        state = [DATitleNodeState new];
        objc_setAssociatedObject(node, DATitleStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [DAActiveTitleNodes addObject:node];
    }
    os_unfair_lock_unlock(&DAHookLock);
    return state;
}

static void DAClearTitleState(DATitleNodeState *state) {
    if (!state) return;
    os_unfair_lock_lock(&DAHookLock);
    state.videoID = nil;
    state.originalAttributedText = nil;
    state.appliedText = nil;
    os_unfair_lock_unlock(&DAHookLock);
}

static void DARecordOriginalTitle(NSString *videoID, NSString *originalTitle) {
    NSString *trimmed =
        [originalTitle stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (videoID.length != 11 || trimmed.length == 0) return;
    os_unfair_lock_lock(&DAHookLock);
    if (!DAOriginalTitleByVideoID[videoID]) {
        if (DAOriginalTitleOrder.count >= 256) {
            NSString *oldest = DAOriginalTitleOrder.firstObject;
            [DAOriginalTitleOrder removeObjectAtIndex:0];
            if (oldest) [DAOriginalTitleByVideoID removeObjectForKey:oldest];
        }
        [DAOriginalTitleOrder addObject:videoID];
    }
    DAOriginalTitleByVideoID[videoID] = trimmed;
    os_unfair_lock_unlock(&DAHookLock);
}

static BOOL DATextMatchesOriginalForVideoID(NSString *text, NSString *videoID) {
    if (videoID.length != 11 || text.length == 0) return NO;
    os_unfair_lock_lock(&DAHookLock);
    NSString *expected = DAOriginalTitleByVideoID[videoID];
    os_unfair_lock_unlock(&DAHookLock);
    if (expected.length == 0) return NO;
    NSString *trimmed =
        [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [trimmed isEqualToString:expected];
}

static BOOL DALooksLikeNonTitleText(NSString *text) {
    NSString *trimmed =
        [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return YES;

    static NSRegularExpression *durationRegex;
    static NSSet<NSString *> *badges;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        durationRegex = [NSRegularExpression
            regularExpressionWithPattern:@"^\\d{1,2}:\\d{2}(:\\d{2})?$"
                                 options:0
                                   error:nil];
        badges = [NSSet setWithArray:@[
            @"live", @"shorts", @"premiere", @"upcoming", @"new", @"4k", @"hd", @"cc",
            @"ad", @"sponsored", @"mix", @"playlist", @"members only", @"fundraiser"
        ]];
    });
    if ([durationRegex firstMatchInString:trimmed
                                  options:0
                                    range:NSMakeRange(0, trimmed.length)] != nil) {
        return YES;
    }
    NSString *lower = trimmed.lowercaseString;
    if ([badges containsObject:lower]) return YES;
    if ([trimmed containsString:@" · "] || [trimmed containsString:@" • "]) return YES;
    for (NSString *marker in @[ @" views", @" view", @" ago", @" watching", @" subscribers" ]) {
        if ([lower containsString:marker]) return YES;
    }
    return NO;
}

static void DACollectNodesOfClass(id root, Class targetClass, NSUInteger depth,
                                  NSUInteger maxDepth, NSUInteger maxCount, NSMutableArray *out) {
    if (!root || !targetClass || depth > maxDepth || out.count >= maxCount) return;
    if ([root isKindOfClass:targetClass]) {
        [out addObject:root];
        if (out.count >= maxCount) return;
    }
    id subnodes = DASendObject(root, @selector(subnodes));
    if (![subnodes isKindOfClass:NSArray.class]) return;
    for (id child in (NSArray *)subnodes) {
        DACollectNodesOfClass(child, targetClass, depth + 1, maxDepth, maxCount, out);
        if (out.count >= maxCount) break;
    }
}

static BOOL DAContainerHasText(id container) {
    NSMutableArray *texts = [NSMutableArray array];
    DACollectNodesOfClass(container, DAELMTextNodeClass, 0, 8, 1, texts);
    return texts.count != 0;
}

static BOOL DANodeIsDescendantOf(id node, id ancestor) {
    id current = node;
    for (NSUInteger depth = 0; current && depth < 12; depth++) {
        if (current == ancestor) return YES;
        current = DASendObject(current, @selector(supernode));
    }
    return NO;
}

static BOOL DAContainerHasOtherVideoID(id container, NSString *videoID) {
    NSMutableArray *images = [NSMutableArray array];
    DACollectNodesOfClass(container, DAELMImageNodeClass, 0, 12, 16, images);
    for (id imgNode in images) {
        DAImageNodeState *st = DAImageStateForNode(imgNode, NO);
        os_unfair_lock_lock(&DAHookLock);
        NSString *otherID = st.videoID;
        os_unfair_lock_unlock(&DAHookLock);
        if (otherID.length == 11 && ![otherID isEqualToString:videoID]) {
            return YES;
        }
    }
    return NO;
}

static BOOL DACellHasSiblingCardOutside(id cell, id ownSubCard) {
    NSMutableArray *images = [NSMutableArray array];
    DACollectNodesOfClass(cell, DAELMImageNodeClass, 0, 12, 16, images);
    for (id img in images) {
        if (DANodeIsDescendantOf(img, ownSubCard)) continue;
        id cur = DASendObject(img, @selector(supernode));
        for (NSUInteger depth = 0; cur && cur != cell && depth < 10; depth++) {
            if (!DANodeIsDescendantOf(ownSubCard, cur) && DAContainerHasText(cur)) {
                return YES;
            }
            cur = DASendObject(cur, @selector(supernode));
        }
    }
    return NO;
}

static id DASubCardForImageNode(id imageNode, id cell, NSString *videoID) {
    NSMutableArray *ancestors = [NSMutableArray array];
    id current = imageNode;
    for (NSUInteger depth = 0; current && depth < 12; depth++) {
        [ancestors addObject:current];
        if (current == cell) break;
        current = DASendObject(current, @selector(supernode));
    }
    id best = nil;
    for (NSUInteger i = 1; i + 1 < ancestors.count; i++) {
        id candidate = ancestors[i];
        if (DAContainerHasOtherVideoID(candidate, videoID) ||
            (best && DACellHasSiblingCardOutside(candidate, best))) break;
        if (DAContainerHasText(candidate)) best = candidate;
    }
    return best;
}

static id DACardContainerForImageNode(id imageNode, NSString *videoID) {
    if (!imageNode || !DAELMCellNodeClass) return nil;
    NSMutableArray *ancestors = [NSMutableArray array];
    id current = imageNode;
    for (NSUInteger depth = 0; current && depth < 12; depth++) {
        [ancestors addObject:current];
        if ([current isKindOfClass:DAELMCellNodeClass]) break;
        current = DASendObject(current, @selector(supernode));
    }
    id cell = ancestors.lastObject;
    if (!cell || ![cell isKindOfClass:DAELMCellNodeClass]) return nil;

    id subCard = DASubCardForImageNode(imageNode, cell, videoID);
    BOOL isMultiVideoShelf = DAContainerHasOtherVideoID(cell, videoID) ||
                             DACellHasSiblingCardOutside(cell, subCard ?: imageNode);
    if (!isMultiVideoShelf) return cell;

    os_unfair_lock_lock(&DAHookLock);
    objc_setAssociatedObject(cell, DACardImageKey, nil, OBJC_ASSOCIATION_ASSIGN);
    os_unfair_lock_unlock(&DAHookLock);

    NSMutableArray *images = [NSMutableArray array];
    DACollectNodesOfClass(cell, DAELMImageNodeClass, 0, 12, 16, images);
    for (id otherImg in images) {
        if (otherImg == imageNode) continue;
        DAImageNodeState *st = DAImageStateForNode(otherImg, NO);
        os_unfair_lock_lock(&DAHookLock);
        NSString *otherID = st.videoID;
        os_unfair_lock_unlock(&DAHookLock);
        if (otherID.length != 11) continue;
        id otherSubCard = DASubCardForImageNode(otherImg, cell, otherID);
        if (otherSubCard && otherSubCard != subCard) {
            os_unfair_lock_lock(&DAHookLock);
            if (st.card && [st.videoID isEqualToString:otherID]) {
                st.card = otherSubCard;
                objc_setAssociatedObject(otherSubCard, DACardImageKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            os_unfair_lock_unlock(&DAHookLock);
        }
    }

    return subCard;
}

static id DACardAncestorForTextNode(id textNode, NSString **videoIDOut) {
    id current = textNode;
    for (NSUInteger depth = 0; current && depth < 12; depth++) {
        os_unfair_lock_lock(&DAHookLock);
        DAImageNodeState *source = objc_getAssociatedObject(current, DACardImageKey);
        NSString *vid = source.card == current && source.titleBinding != DAWaitingForVideoID ? source.videoID : nil;
        os_unfair_lock_unlock(&DAHookLock);
        if ([vid isKindOfClass:NSString.class] && vid.length == 11) {
            if (videoIDOut) *videoIDOut = vid;
            return current;
        }
        if (DAELMCellNodeClass && [current isKindOfClass:DAELMCellNodeClass]) return current;
        current = DASendObject(current, @selector(supernode));
    }
    return nil;
}

static CGFloat DAFontSizeOfAttributedString(NSAttributedString *attr) {
    if (attr.length == 0) return 0.0;
    UIFont *font = [attr attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    return [font isKindOfClass:UIFont.class] ? font.pointSize : 0.0;
}

static void DAApplyImageToNodeOnMain(id node, NSString *videoID, NSUInteger generation, UIImage *image) {
    void (^work)(void) = ^{
        if (!node || !image) return;
        DAImageNodeState *state = DAImageStateForNode(node, NO);
        if (!state) return;

        os_unfair_lock_lock(&DAHookLock);
        BOOL matches = [state.videoID isEqualToString:videoID] && state.generation == generation;
        if (matches) state.replacementImage = image;
        BOOL shouldApply = matches && DAReplacingThumbnails();
        os_unfair_lock_unlock(&DAHookLock);
        if (!shouldApply) return;

        if (![node respondsToSelector:@selector(setImage:)]) return;
        os_unfair_lock_lock(&DAHookLock);
        state.applyingReplacement = YES;
        os_unfair_lock_unlock(&DAHookLock);
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(node, @selector(setImage:), image);
        } @catch (__unused NSException *e) {
        } @finally {
            os_unfair_lock_lock(&DAHookLock);
            state.applyingReplacement = NO;
            os_unfair_lock_unlock(&DAHookLock);
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

static void DAWriteAttributedTitleToNode(id textNode, NSString *videoID, NSString *dearrowTitle) {
    void (^work)(void) = ^{
        if (!textNode || dearrowTitle.length == 0) return;
        if (![textNode respondsToSelector:@selector(attributedText)] ||
            ![textNode respondsToSelector:@selector(setAttributedText:)]) {
            return;
        }
        id currentObj = DASendObject(textNode, @selector(attributedText));
        if (![currentObj isKindOfClass:NSAttributedString.class]) return;
        NSAttributedString *current = (NSAttributedString *)currentObj;
        if (current.length == 0) return;

        DATitleNodeState *state = DATitleStateForNode(textNode, YES);
        NSString *boundID = nil;
        id card = DACardAncestorForTextNode(textNode, &boundID);
        if (card && ![boundID isEqualToString:videoID]) return;
        os_unfair_lock_lock(&DAHookLock);
        state.cardTitle = card != nil;
        BOOL sameVideo = [state.videoID isEqualToString:videoID];
        BOOL showingReplacement = card ? current == state.appliedText
                                       : [current.string isEqualToString:state.appliedText.string];
        if (!sameVideo || !state.originalAttributedText || (state.appliedText && !showingReplacement)) {
            state.videoID = videoID;
            state.originalAttributedText = [current copy];
            state.appliedText = nil;
        }
        NSAttributedString *baseAttr = state.originalAttributedText ?: current;
        if (card) {
            DAImageNodeState *source = objc_getAssociatedObject(card, DACardImageKey);
            source.titleNode = textNode;
            source.boundTitle = baseAttr.string;
        }
        os_unfair_lock_unlock(&DAHookLock);

        DARecordOriginalTitle(videoID, baseAttr.string);

        if (!DAReplacingTitles()) return;
        if ([current.string isEqualToString:dearrowTitle]) return;

        NSDictionary *attrs = [baseAttr attributesAtIndex:0 effectiveRange:NULL];
        NSAttributedString *replacement =
            [[NSAttributedString alloc] initWithString:dearrowTitle attributes:attrs];

        os_unfair_lock_lock(&DAHookLock);
        state.appliedText = replacement;
        state.applyingReplacement = YES;
        os_unfair_lock_unlock(&DAHookLock);
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(textNode, @selector(setAttributedText:), replacement);
        } @catch (__unused NSException *e) {
        } @finally {
            os_unfair_lock_lock(&DAHookLock);
            state.applyingReplacement = NO;
            os_unfair_lock_unlock(&DAHookLock);
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

static id DAPickTitleTextNodeInCard(id cardContainer, NSString *videoID, BOOL includeFiltered) {
    if (!cardContainer || !DAELMTextNodeClass) return nil;
    NSMutableArray *textNodes = [NSMutableArray array];
    DACollectNodesOfClass(cardContainer, DAELMTextNodeClass, 0, 12, 16, textNodes);
    if (textNodes.count == 0) return nil;

    for (id tn in textNodes) {
        DATitleNodeState *st = DATitleStateForNode(tn, NO);
        os_unfair_lock_lock(&DAHookLock);
        BOOL boundHere = [st.videoID isEqualToString:videoID];
        os_unfair_lock_unlock(&DAHookLock);
        if (boundHere) return tn;
    }

    id bestNode = nil;
    CGFloat bestSize = -1.0;
    for (id tn in textNodes) {
        id attrObj = DASendObject(tn, @selector(attributedText));
        if (![attrObj isKindOfClass:NSAttributedString.class]) continue;
        NSAttributedString *attr = (NSAttributedString *)attrObj;
        if (!attr.length || (!includeFiltered && DALooksLikeNonTitleText(attr.string))) continue;
        CGFloat pt = DAFontSizeOfAttributedString(attr);
        if (bestNode == nil || pt > bestSize + 0.25) {
            bestNode = tn;
            bestSize = pt;
        }
    }
    return bestNode;
}

static BOOL DATitleStillBound(id card, id node, NSString *videoID, DATitleNodeState *title) {
    id attr = DASendObject(node, @selector(attributedText));
    NSString *text = [attr isKindOfClass:NSAttributedString.class] ? [attr string] : nil;
    os_unfair_lock_lock(&DAHookLock);
    DAImageNodeState *source = objc_getAssociatedObject(card, DACardImageKey);
    BOOL current = source.card == card && source.titleBinding != DAWaitingForVideoID &&
                   [source.videoID isEqualToString:videoID];
    // A recycled cell can receive its next title before its next thumbnail URL.
    if (current && source.titleNode == node && source.titleBinding == DAWaitingForTitle) {
        source.boundTitle = text;
        source.titleBinding = DATitleBound;
    } else if (current && source.titleNode == node && ![text isEqualToString:source.boundTitle] &&
               (!attr || attr != title.appliedText) &&
               ![text isEqualToString:title.originalAttributedText.string]) {
        source.titleBinding = DAWaitingForVideoID;
        current = NO;
    }
    os_unfair_lock_unlock(&DAHookLock);
    return current;
}

static void DAApplyTitleToCard(id cardContainer, NSString *videoID, NSString *dearrowTitle,
                               DAImageNodeState *state, NSUInteger generation) {
    if (!cardContainer || videoID.length != 11 || dearrowTitle.length == 0) return;
    void (^work)(void) = ^{
        os_unfair_lock_lock(&DAHookLock);
        DAImageNodeState *source = objc_getAssociatedObject(cardContainer, DACardImageKey);
        BOOL current = source == state && source.card == cardContainer &&
                       source.generation == generation && source.titleBinding == DATitleBound;
        os_unfair_lock_unlock(&DAHookLock);
        if (!current) return;

        id titleNode = DAPickTitleTextNodeInCard(cardContainer, videoID, NO);
        if (titleNode && DATitleStillBound(cardContainer, titleNode, videoID, DATitleStateForNode(titleNode, NO))) {
            DAWriteAttributedTitleToNode(titleNode, videoID, dearrowTitle);
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

static void DARestoreTitle(id node, NSString *videoID, BOOL retire) {
    void (^work)(void) = ^{
        DATitleNodeState *state = DATitleStateForNode(node, NO);
        if (!state || ![node respondsToSelector:@selector(setAttributedText:)]) return;
        if (retire) {
            NSString *boundID = nil;
            DACardAncestorForTextNode(node, &boundID);
            if ([boundID isEqualToString:videoID]) return;
        }
        id current = retire ? DASendObject(node, @selector(attributedText)) : nil;
        os_unfair_lock_lock(&DAHookLock);
        if (![state.videoID isEqualToString:videoID]) {
            os_unfair_lock_unlock(&DAHookLock);
            return;
        }
        NSAttributedString *original = state.originalAttributedText;
        if (retire) {
            // Equal words, even with equal attributes, can be the next video's native title.
            if (!current || current != state.appliedText) original = nil;
            state.videoID = nil;
            state.originalAttributedText = nil;
        }
        state.appliedText = nil;
        state.applyingReplacement = original != nil;
        os_unfair_lock_unlock(&DAHookLock);
        if (!original) return;
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(node, @selector(setAttributedText:), original);
        } @catch (__unused NSException *e) {
        } @finally {
            os_unfair_lock_lock(&DAHookLock);
            state.applyingReplacement = NO;
            os_unfair_lock_unlock(&DAHookLock);
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

static void DANoteImageURL(id imageNode, id urlObj) {
    NSString *videoID = DAExtractVideoIDFromURLString(DAURLString(urlObj));
    DAImageNodeState *state = DAImageStateForNode(imageNode, videoID != nil);
    if (!state) return;

    id previousTitle = nil;
    os_unfair_lock_lock(&DAHookLock);
    NSString *previousID = state.videoID;
    if (![previousID isEqualToString:videoID]) {
        previousTitle = state.titleNode;
        state.titleBinding = state.card && previousTitle && state.titleBinding != DAWaitingForVideoID
            ? DAWaitingForTitle : DATitleBound;
        state.card = nil;
        state.videoID = videoID;
        state.originalImage = nil;
        state.replacementImage = nil;
        state.generation += 1;
    }
    NSUInteger generation = state.generation;
    os_unfair_lock_unlock(&DAHookLock);
    if (previousTitle && previousID) DARestoreTitle(previousTitle, previousID, YES);
    if (!videoID) return;

    id card = DACardContainerForImageNode(imageNode, videoID);
    id titleNode = DAPickTitleTextNodeInCard(card, videoID, YES);
    id attr = DASendObject(titleNode, @selector(attributedText));
    os_unfair_lock_lock(&DAHookLock);
    if (state.generation != generation) {
        os_unfair_lock_unlock(&DAHookLock);
        return;
    }
    state.card = card;
    if (state.titleBinding == DAWaitingForTitle && state.titleNode != titleNode) {
        state.titleBinding = DATitleBound;
    }
    state.titleNode = titleNode;
    state.boundTitle = [attr isKindOfClass:NSAttributedString.class] ? [attr string] : nil;
    if (card) objc_setAssociatedObject(card, DACardImageKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    os_unfair_lock_unlock(&DAHookLock);

    if (!DAReplacingThumbnails() && !DAReplacingTitles()) return;

    if (DAReplacingThumbnails()) {
        UIImage *cachedImg = DACachedThumbnailForVideoID(videoID);
        if (cachedImg) {
            DAApplyImageToNodeOnMain(imageNode, videoID, generation, cachedImg);
        }
    }

    DABrandingRecord *cachedBranding = DACachedBrandingForVideoID(videoID);
    if (cachedBranding) {
        if (DAReplacingTitles() && cachedBranding.title.length > 0 && card) {
            DAApplyTitleToCard(card, videoID, cachedBranding.title, state, generation);
        }
        if (DAReplacingThumbnails() && cachedBranding.thumbnailTimestamp != nil &&
            !DACachedThumbnailForVideoID(videoID)) {
            __weak id weakNode = imageNode;
            DARequestThumbnailForVideoID(videoID, cachedBranding.thumbnailTimestamp.doubleValue,
                                         ^(UIImage *image) {
                id strongNode = weakNode;
                if (strongNode && image) {
                    DAApplyImageToNodeOnMain(strongNode, videoID, generation, image);
                }
            });
        }
        return;
    }

    __weak id weakNode = imageNode;
    __weak id weakCard = card;
    DARequestBrandingForVideoID(videoID, ^(DABrandingRecord *record, BOOL networkError) {
        if (networkError || !record) return;
        id strongNode = weakNode;
        id strongCard = weakCard;
        if (DAReplacingTitles() && record.title.length > 0 && strongCard) {
            DAApplyTitleToCard(strongCard, videoID, record.title, state, generation);
        }
        if (DAReplacingThumbnails() && record.thumbnailTimestamp != nil && strongNode) {
            UIImage *ready = DACachedThumbnailForVideoID(videoID);
            if (ready) {
                DAApplyImageToNodeOnMain(strongNode, videoID, generation, ready);
            } else {
                DARequestThumbnailForVideoID(videoID, record.thumbnailTimestamp.doubleValue,
                                             ^(UIImage *image) {
                    id liveNode = weakNode;
                    if (liveNode && image) {
                        DAApplyImageToNodeOnMain(liveNode, videoID, generation, image);
                    }
                });
            }
        }
    });
}

static id HookedELMDownloadImage(id self, SEL _cmd, id URL, BOOL shouldRetry,
                                 id callbackQueue, id progress, id completion) {
    DANoteImageURL(self, URL);
    return ((id (*)(id, SEL, id, BOOL, id, id, id))OriginalDownloadImage)(
        self, _cmd, URL, shouldRetry, callbackQueue, progress, completion);
}

static void HookedELMCachedImage(id self, SEL _cmd, id URL, id callbackQueue, id completion) {
    DANoteImageURL(self, URL);
    ((void (*)(id, SEL, id, id, id))OriginalCachedImage)(
        self, _cmd, URL, callbackQueue, completion);
}

static void HookedELMDidEnterVisible(id self, SEL _cmd) {
    ((void (*)(id, SEL))OriginalImageDidEnterVisible)(self, _cmd);
    if (!DAReplacingThumbnails()) return;
    DAImageNodeState *state = DAImageStateForNode(self, NO);
    if (!state) return;

    os_unfair_lock_lock(&DAHookLock);
    NSString *vid = state.videoID;
    NSUInteger gen = state.generation;
    UIImage *replacement = state.replacementImage;
    os_unfair_lock_unlock(&DAHookLock);

    if (vid.length != 11) return;
    if (!replacement) replacement = DACachedThumbnailForVideoID(vid);
    if (replacement) {
        id currentImg = DASendObject(self, @selector(image));
        if (currentImg != replacement) {
            DAApplyImageToNodeOnMain(self, vid, gen, replacement);
        }
    }
}

// Intercepts ASImageNode -setImage: (which ASNetworkImageNode's _locked__setImage: invokes via
// [super setImage:] when YouTube's async download completes) so YouTube's clickbait thumbnail
// cannot overwrite a ready DeArrow thumbnail, while preserving originalImage for live toggle-off.
static void HookedASSetImage(id self, SEL _cmd, UIImage *image) {
    if (!DAELMImageNodeClass || ![self isKindOfClass:DAELMImageNodeClass]) {
        ((void (*)(id, SEL, id))OriginalASSetImage)(self, _cmd, image);
        return;
    }
    DAImageNodeState *state = DAImageStateForNode(self, NO);
    if (!state) {
        ((void (*)(id, SEL, id))OriginalASSetImage)(self, _cmd, image);
        return;
    }

    UIImage *toSet = image;
    os_unfair_lock_lock(&DAHookLock);
    BOOL isOurMainApply = state.applyingReplacement && NSThread.isMainThread;
    if (state.videoID.length == 11 && !isOurMainApply) {
        if (image && image != state.replacementImage) {
            state.originalImage = image;
        }
        if (DAReplacingThumbnails()) {
            UIImage *replacement = state.replacementImage;
            if (replacement) toSet = replacement;
        }
    }
    os_unfair_lock_unlock(&DAHookLock);

    ((void (*)(id, SEL, id))OriginalASSetImage)(self, _cmd, toSet);
}

static void HookedELMTextApplyProperties(id self, SEL _cmd) {
    ((void (*)(id, SEL))OriginalTextApplyProperties)(self, _cmd);

    DATitleNodeState *existing = DATitleStateForNode(self, NO);
    NSString *videoID = nil;
    id card = DACardAncestorForTextNode(self, &videoID);
    if (card) {
        if (!videoID || !DATitleStillBound(card, self, videoID, existing)) {
            DAClearTitleState(existing);
            return;
        }
        if (existing) {
            os_unfair_lock_lock(&DAHookLock);
            BOOL stale = ![existing.videoID isEqualToString:videoID];
            os_unfair_lock_unlock(&DAHookLock);
            if (stale) DAClearTitleState(existing);
        }
        if (!DAReplacingTitles()) return;
        DABrandingRecord *record = DACachedBrandingForVideoID(videoID);
        if (record.title.length > 0) {
            id picked = DAPickTitleTextNodeInCard(card, videoID, NO);
            if (picked == self) {
                DAWriteAttributedTitleToNode(self, videoID, record.title);
            }
        }
        return;
    }

    os_unfair_lock_lock(&DAHookLock);
    NSString *activeID = DAActivePlayerVideoID;
    BOOL wasCard = existing.cardTitle;
    os_unfair_lock_unlock(&DAHookLock);
    if (wasCard) {
        DAClearTitleState(existing);
        return;
    }

    id attrObj = DASendObject(self, @selector(attributedText));
    NSString *text = [attrObj isKindOfClass:NSAttributedString.class]
        ? ((NSAttributedString *)attrObj).string : nil;

    if (activeID.length == 11 && text.length > 0 &&
        DATextMatchesOriginalForVideoID(text, activeID)) {
        if (DAReplacingTitles()) {
            DABrandingRecord *record = DACachedBrandingForVideoID(activeID);
            if (record.title.length > 0) {
                DAWriteAttributedTitleToNode(self, activeID, record.title);
            }
        }
        return;
    }

    if (existing) {
        os_unfair_lock_lock(&DAHookLock);
        BOOL matchesApplied = existing.appliedText.length > 0 &&
                              [text isEqualToString:existing.appliedText.string];
        BOOL matchesOrig = existing.originalAttributedText.string.length > 0 &&
                           [text isEqualToString:existing.originalAttributedText.string];
        BOOL keepForActive = activeID.length == 11 &&
                             [existing.videoID isEqualToString:activeID] &&
                             (matchesApplied || matchesOrig);
        os_unfair_lock_unlock(&DAHookLock);
        if (!keepForActive) DAClearTitleState(existing);
    }
}

static void DAObservePlayerVideoID(id value) {
    NSString *validID = DAValidateVideoID([value isKindOfClass:NSString.class] ? value : nil);
    if (!validID) return;
    BOOL changed = NO;
    os_unfair_lock_lock(&DAHookLock);
    if (![DAActivePlayerVideoID isEqualToString:validID]) {
        DAActivePlayerVideoID = validID;
        changed = YES;
    }
    os_unfair_lock_unlock(&DAHookLock);
    if (changed && DAReplacingTitles() && !DACachedBrandingForVideoID(validID)) {
        DARequestBrandingForVideoID(validID, ^(DABrandingRecord *record, BOOL networkError) {
            (void)record;
            (void)networkError;
        });
    }
}

static id HookedPlayerContentVideoID(id self, SEL _cmd) {
    id value = ((id (*)(id, SEL))OriginalPlayerContentVideoID)(self, _cmd);
    DAObservePlayerVideoID(value);
    return value;
}

static id HookedWatchContentVideoID(id self, SEL _cmd) {
    id value = ((id (*)(id, SEL))OriginalWatchContentVideoID)(self, _cmd);
    DAObservePlayerVideoID(value);
    return value;
}

static void HookedFormattedLabelSetText(id self, SEL _cmd, NSAttributedString *value) {
    NSAttributedString *toSet = value;
    BOOL replaced = NO;
    DATitleNodeState *existing = DATitleStateForNode(self, NO);
    BOOL isApplying = NO;
    if (existing) {
        os_unfair_lock_lock(&DAHookLock);
        isApplying = existing.applyingReplacement && NSThread.isMainThread;
        os_unfair_lock_unlock(&DAHookLock);
    }

    NSString *activeID = nil;
    if (!isApplying && [value isKindOfClass:NSAttributedString.class] && value.length > 0) {
        os_unfair_lock_lock(&DAHookLock);
        activeID = DAActivePlayerVideoID;
        os_unfair_lock_unlock(&DAHookLock);
        if (DAReplacingTitles() && activeID.length == 11 &&
            DATextMatchesOriginalForVideoID(value.string, activeID)) {
            DABrandingRecord *record = DACachedBrandingForVideoID(activeID);
            if (record.title.length > 0) {
                DATitleNodeState *state = existing ?: DATitleStateForNode(self, YES);
                NSDictionary *attrs = [value attributesAtIndex:0 effectiveRange:NULL];
                toSet = [[NSAttributedString alloc] initWithString:record.title attributes:attrs];
                os_unfair_lock_lock(&DAHookLock);
                state.videoID = activeID;
                state.originalAttributedText = [value copy];
                state.appliedText = toSet;
                os_unfair_lock_unlock(&DAHookLock);
                replaced = YES;
            }
        }
    }

    if (existing && !isApplying && !replaced) {
        NSString *incoming = [value isKindOfClass:NSAttributedString.class] ? value.string : nil;
        os_unfair_lock_lock(&DAHookLock);
        BOOL matchesApplied = existing.appliedText.length > 0 &&
                              [incoming isEqualToString:existing.appliedText.string];
        BOOL matchesOrig = existing.originalAttributedText.string.length > 0 &&
                           [incoming isEqualToString:existing.originalAttributedText.string];
        BOOL keep = activeID.length == 11 &&
                    [existing.videoID isEqualToString:activeID] &&
                    (matchesApplied || matchesOrig);
        os_unfair_lock_unlock(&DAHookLock);
        if (!keep) DAClearTitleState(existing);
    }

    ((void (*)(id, SEL, id))OriginalFormattedLabelSetText)(self, _cmd, toSet);
}

void DARefreshActiveNodes(void) {
    void (^work)(void) = ^{
        BOOL thumbsOn = DAReplacingThumbnails();
        BOOL titlesOn = DAReplacingTitles();

        NSArray *imgNodes;
        NSArray *txtNodes;
        os_unfair_lock_lock(&DAHookLock);
        imgNodes = DAActiveImageNodes.allObjects;
        txtNodes = DAActiveTitleNodes.allObjects;
        os_unfair_lock_unlock(&DAHookLock);

        for (id node in imgNodes) {
            DAImageNodeState *st = DAImageStateForNode(node, NO);
            if (!st) continue;
            os_unfair_lock_lock(&DAHookLock);
            NSString *vid = st.videoID;
            UIImage *orig = st.originalImage;
            UIImage *repl = st.replacementImage ?: (vid ? DACachedThumbnailForVideoID(vid) : nil);
            UIImage *target = thumbsOn ? repl : orig;
            if (target) st.applyingReplacement = YES;
            os_unfair_lock_unlock(&DAHookLock);
            if (target && [node respondsToSelector:@selector(setImage:)]) {
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(node, @selector(setImage:), target);
                } @catch (__unused NSException *e) {
                }
            }
            if (target) {
                os_unfair_lock_lock(&DAHookLock);
                st.applyingReplacement = NO;
                os_unfair_lock_unlock(&DAHookLock);
            }
        }

        for (id node in txtNodes) {
            DATitleNodeState *st = DATitleStateForNode(node, NO);
            if (!st) continue;
            os_unfair_lock_lock(&DAHookLock);
            NSString *vid = st.videoID;
            NSAttributedString *orig = st.originalAttributedText;
            BOOL cardTitle = st.cardTitle;
            os_unfair_lock_unlock(&DAHookLock);
            if (!orig) continue;
            if (cardTitle) {
                NSString *boundID = nil;
                id card = DACardAncestorForTextNode(node, &boundID);
                if (![boundID isEqualToString:vid] || !DATitleStillBound(card, node, vid, st)) {
                    DARestoreTitle(node, vid, YES);
                    continue;
                }
            }

            if (titlesOn && vid.length == 11) {
                DABrandingRecord *rec = DACachedBrandingForVideoID(vid);
                if (rec.title.length > 0) {
                    DAWriteAttributedTitleToNode(node, vid, rec.title);
                    continue;
                }
            }
            DARestoreTitle(node, vid, NO);
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

BOOL DAInstallHooks(void) {
    DAInitHookState();

    DAELMImageNodeClass = NSClassFromString(@"ELMImageNode");
    DAELMTextNodeClass = NSClassFromString(@"ELMTextNode");
    DAELMCellNodeClass = NSClassFromString(@"ELMCellNode");
    Class asImageNodeClass = NSClassFromString(@"ASImageNode");

    BOOL ok = YES;
    ok &= DAReplaceMethod(
        DAELMImageNodeClass,
        @selector(downloadImageWithURL:shouldRetry:callbackQueue:downloadProgress:completion:),
        "@52@0:8@16B24@28@?36@?44", YES,
        (IMP)HookedELMDownloadImage, &OriginalDownloadImage);
    ok &= DAReplaceMethod(
        DAELMImageNodeClass,
        @selector(cachedImageWithURL:callbackQueue:completion:),
        "v40@0:8@16@24@?32", YES,
        (IMP)HookedELMCachedImage, &OriginalCachedImage);
    ok &= DAReplaceMethod(
        DAELMTextNodeClass,
        @selector(controllerDidApplyProperties),
        "v16@0:8", YES,
        (IMP)HookedELMTextApplyProperties, &OriginalTextApplyProperties);

    DAReplaceMethod(
        asImageNodeClass,
        @selector(setImage:),
        "v24@0:8@16", YES,
        (IMP)HookedASSetImage, &OriginalASSetImage);
    DAReplaceMethod(
        DAELMImageNodeClass,
        @selector(didEnterVisibleState),
        "v16@0:8", YES,
        (IMP)HookedELMDidEnterVisible, &OriginalImageDidEnterVisible);
    DAReplaceMethod(
        NSClassFromString(@"YTPlayerViewController"),
        @selector(contentVideoID),
        "@16@0:8", YES,
        (IMP)HookedPlayerContentVideoID, &OriginalPlayerContentVideoID);
    DAReplaceMethod(
        NSClassFromString(@"YTWatchPlaybackController"),
        @selector(contentVideoID),
        "@16@0:8", YES,
        (IMP)HookedWatchContentVideoID, &OriginalWatchContentVideoID);
    DAReplaceMethod(
        NSClassFromString(@"YTFormattedStringLabel"),
        @selector(setAttributedText:),
        "v24@0:8@16", YES,
        (IMP)HookedFormattedLabelSetText, &OriginalFormattedLabelSetText);

    return ok;
}
