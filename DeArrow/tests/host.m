#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <arpa/inet.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <unistd.h>
#import "DAInternal.h"

@interface ASDisplayNode : NSObject
@property (nonatomic, weak) ASDisplayNode *supernode;
@property (nonatomic, strong) NSMutableArray<ASDisplayNode *> *subnodes;
- (void)addSubnode:(ASDisplayNode *)node;
@end

@implementation ASDisplayNode
- (instancetype)init {
    self = [super init];
    if (self) _subnodes = [NSMutableArray array];
    return self;
}
- (void)addSubnode:(ASDisplayNode *)node {
    node.supernode = self;
    [self.subnodes addObject:node];
}
@end

@interface ASControlNode : ASDisplayNode
@end
@implementation ASControlNode
@end

@interface ASImageNode : ASControlNode
@property (nonatomic, strong) UIImage *image;
@end
@implementation ASImageNode
@end

@interface ASNetworkImageNode : ASImageNode
- (void)_deliverAsyncDownloadedImage:(UIImage *)img;
@end
@implementation ASNetworkImageNode
// Mirrors YouTube 21.47.6's _locked__setImage: -> [super setImage:] path.
- (void)_deliverAsyncDownloadedImage:(UIImage *)img {
    [super setImage:img];
}
@end

@interface ELMImageNode : ASNetworkImageNode
- (id)downloadImageWithURL:(id)URL shouldRetry:(BOOL)shouldRetry callbackQueue:(id)queue
          downloadProgress:(void (^)(CGFloat))progress
                completion:(void (^)(id, NSError *, id, id))completion;
- (void)cachedImageWithURL:(id)URL callbackQueue:(id)queue
                completion:(void (^)(id, NSUInteger))completion;
- (void)didEnterVisibleState;
@end
@implementation ELMImageNode
- (id)downloadImageWithURL:(id)URL shouldRetry:(BOOL)shouldRetry callbackQueue:(id)queue
          downloadProgress:(void (^)(CGFloat))progress
                completion:(void (^)(id, NSError *, id, id))completion {
    (void)URL; (void)shouldRetry; (void)queue; (void)progress; (void)completion;
    return @"dl-token";
}
- (void)cachedImageWithURL:(id)URL callbackQueue:(id)queue
                completion:(void (^)(id, NSUInteger))completion {
    (void)URL; (void)queue; (void)completion;
}
- (void)didEnterVisibleState {}
@end

@interface ASTextNode : ASControlNode
@property (nonatomic, copy) NSAttributedString *attributedText;
@end
@implementation ASTextNode
@end

@interface ELMTextNode : ASTextNode
- (void)controllerDidApplyProperties;
@end
@implementation ELMTextNode
- (void)controllerDidApplyProperties {}
@end

@interface ASCellNode : ASDisplayNode
@end
@implementation ASCellNode
@end

@interface ELMCellNode : ASCellNode
@end
@implementation ELMCellNode
@end

@interface YTPlayerViewController : NSObject
@property (nonatomic, copy) NSString *contentVideoID;
@end
@implementation YTPlayerViewController
@end

@interface YTWatchPlaybackController : NSObject
@property (nonatomic, copy) NSString *contentVideoID;
@end
@implementation YTWatchPlaybackController
@end

@interface YTFormattedStringLabel : UILabel
@end
@implementation YTFormattedStringLabel
@end

static NSMutableArray<NSNumber *> *MockTweaks;

@interface YTSettingsGroupData : NSObject
@property (nonatomic) NSUInteger type;
+ (NSMutableArray<NSNumber *> *)tweaks;
- (NSArray<NSNumber *> *)orderedCategories;
@end
@implementation YTSettingsGroupData
+ (NSMutableArray<NSNumber *> *)tweaks {
    if (!MockTweaks) MockTweaks = [NSMutableArray arrayWithObject:@(0x686B7462)];
    return MockTweaks;
}
- (NSArray<NSNumber *> *)orderedCategories {
    return self.type == 0x70737974 ? [YTSettingsGroupData tweaks] : @[];
}
@end

@interface YTSettingsSectionItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *titleDescription;
@property (nonatomic, copy) NSString *accessibilityIdentifier;
@property (nonatomic) BOOL switchOn;
@property (nonatomic, copy) BOOL (^switchBlock)(id cell, BOOL on);
@property (nonatomic, copy) NSString * (^detailTextBlock)(void);
@property (nonatomic, copy) BOOL (^selectBlock)(id cell, NSUInteger idx);
+ (id)switchItemWithTitle:(NSString *)title
         titleDescription:(NSString *)desc
  accessibilityIdentifier:(NSString *)aid
                 switchOn:(BOOL)on
              switchBlock:(BOOL (^)(id, BOOL))block
            settingItemId:(int)itemID;
+ (id)itemWithTitle:(NSString *)title
           titleDescription:(NSString *)desc
    accessibilityIdentifier:(NSString *)aid
            detailTextBlock:(NSString * (^)(void))detail
                selectBlock:(BOOL (^)(id, NSUInteger))select;
@end
@implementation YTSettingsSectionItem
+ (id)switchItemWithTitle:(NSString *)title titleDescription:(NSString *)desc
  accessibilityIdentifier:(NSString *)aid switchOn:(BOOL)on
              switchBlock:(BOOL (^)(id, BOOL))block settingItemId:(int)itemID {
    (void)itemID;
    YTSettingsSectionItem *item = [self new];
    item.title = title; item.titleDescription = desc; item.accessibilityIdentifier = aid;
    item.switchOn = on; item.switchBlock = block;
    return item;
}
+ (id)itemWithTitle:(NSString *)title titleDescription:(NSString *)desc
accessibilityIdentifier:(NSString *)aid detailTextBlock:(NSString * (^)(void))detail
        selectBlock:(BOOL (^)(id, NSUInteger))select {
    YTSettingsSectionItem *item = [self new];
    item.title = title; item.titleDescription = desc; item.accessibilityIdentifier = aid;
    item.detailTextBlock = detail; item.selectBlock = select;
    return item;
}
@end

@interface MockSettingsDelegate : NSObject
@property (nonatomic, strong) NSMutableArray *lastItems;
@property (nonatomic) NSUInteger lastCategory;
@property (nonatomic, copy) NSString *lastTitle;
- (void)setSectionItems:(NSMutableArray *)items forCategory:(NSUInteger)category
                  title:(NSString *)title icon:(id)icon
       titleDescription:(NSString *)desc headerHidden:(BOOL)hidden;
@end
@implementation MockSettingsDelegate
- (void)setSectionItems:(NSMutableArray *)items forCategory:(NSUInteger)category
                  title:(NSString *)title icon:(id)icon
       titleDescription:(NSString *)desc headerHidden:(BOOL)hidden {
    (void)icon; (void)desc; (void)hidden;
    self.lastItems = items;
    self.lastCategory = category;
    self.lastTitle = title;
}
@end

@interface YTSettingsSectionItemManager : NSObject {
    id _dataDelegate;
}
- (instancetype)initWithDelegate:(id)delegate;
- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry;
@end
@implementation YTSettingsSectionItemManager
- (instancetype)initWithDelegate:(id)delegate {
    self = [super init];
    if (self) _dataDelegate = delegate;
    return self;
}
- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry {
    (void)category; (void)entry;
}
@end

static UIImage *SolidImage(UIColor *color, CGSize size) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [color setFill];
        [ctx fillRect:CGRectMake(0, 0, size.width, size.height)];
    }];
}

static NSAttributedString *Attr(NSString *s, CGFloat pt) {
    return [[NSAttributedString alloc]
        initWithString:s
            attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:pt]}];
}

static void SpinMainRunLoop(NSTimeInterval seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while ([until timeIntervalSinceNow] > 0) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
}

static int StartLoopbackBrandingServer(uint16_t *portOut, int maxRequests) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(fd, 8) < 0) {
        close(fd);
        return -1;
    }
    socklen_t len = sizeof(addr);
    if (getsockname(fd, (struct sockaddr *)&addr, &len) < 0) {
        close(fd);
        return -1;
    }
    *portOut = ntohs(addr.sin_port);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        const char *body =
            "{\"titles\":[{\"title\":\"Clean Rollover Title\",\"original\":false,\"votes\":3,\"locked\":false}],"
            "\"thumbnails\":[]}";
        char resp[512];
        int respLen = snprintf(
            resp, sizeof(resp),
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n%s",
            strlen(body), body);
        for (int i = 0; i < maxRequests; i++) {
            int client = accept(fd, NULL, NULL);
            if (client < 0) break;
            char req[1024];
            (void)read(client, req, sizeof(req));
            (void)write(client, resp, (size_t)respLen);
            close(client);
        }
        close(fd);
    });
    return fd;
}

static NSMutableString *TestLog;

static void LogLine(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    [TestLog appendFormat:@"%@\n", line];
    fprintf(stdout, "%s\n", line.UTF8String);
    fflush(stdout);
}

static void FlushLogAndExit(int code) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *path = [docs stringByAppendingPathComponent:@"test-result.txt"];
    [TestLog writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    fflush(stdout);
    fflush(stderr);
    exit(code);
}

#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        LogLine(@"FAIL: %s (line %d)", msg, __LINE__); \
        FlushLogAndExit(1); \
    } \
} while (0)

static void RunAllTests(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    TestLog = [NSMutableString string];
    LogLine(@"Starting DeArrow iOS Simulator tests...");
    DARegisterDefaultPreferences();
    DAClearAllCaches();
    DASetEnabled(YES);
    DASetReplaceTitles(YES);
    DASetReplaceThumbnails(YES);

    CHECK([DAExtractVideoIDFromURLString(@"https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg") isEqualToString:@"dQw4w9WgXcQ"], "vi URL");
    CHECK([DAExtractVideoIDFromURLString(@"https://i.ytimg.com/vi_webp/abc-_012345/maxresdefault.webp") isEqualToString:@"abc-_012345"], "vi_webp URL");
    CHECK(DAExtractVideoIDFromURLString(@"https://yt3.ggpht.com/ytc/avatar=s88-c-k") == nil, "avatar URL ignored");
    CHECK(DAValidateVideoID(@"short") == nil, "short id rejected");

    DABrandingRecord *r1 = DAParseBrandingJSON(@"dQw4w9WgXcQ", @{
        @"titles" : @[ @{@"title" : @"Review of >iPhone >18 Pro", @"original" : @NO, @"votes" : @2, @"locked" : @NO} ],
        @"thumbnails" : @[ @{@"timestamp" : @12.5, @"original" : @NO, @"votes" : @1, @"locked" : @NO} ]
    });
    CHECK([r1.title isEqualToString:@"Review of iPhone 18 Pro"], "title > stripped");
    CHECK(fabs(r1.thumbnailTimestamp.doubleValue - 12.5) < 0.001, "timestamp parsed");

    DABrandingRecord *rOrig = DAParseBrandingJSON(@"dQw4w9WgXcQ", @{
        @"titles" : @[
            @{@"title" : @"Original", @"original" : @YES, @"votes" : @5, @"locked" : @NO},
            @{@"title" : @"Lower ranked", @"original" : @NO, @"votes" : @1, @"locked" : @NO}
        ],
        @"thumbnails" : @[ @{@"timestamp" : NSNull.null, @"original" : @YES, @"votes" : @5, @"locked" : @NO} ]
    });
    CHECK(rOrig.title == nil, "original:true title respected");
    CHECK(rOrig.thumbnailTimestamp == nil, "original:true thumb respected");

    DABrandingRecord *rNeg = DAParseBrandingJSON(@"dQw4w9WgXcQ", @{
        @"titles" : @[ @{@"title" : @"Bad", @"original" : @NO, @"votes" : @(-2), @"locked" : @NO} ],
        @"thumbnails" : @[ @{@"timestamp" : @5.0, @"original" : @NO, @"votes" : @(-1), @"locked" : @NO} ]
    });
    CHECK(rNeg.title == nil && rNeg.thumbnailTimestamp == nil, "negative votes rejected");

    DABrandingRecord *rNull = DAParseBrandingJSON(@"dQw4w9WgXcQ", @{
        @"titles" : @[ @{@"title" : @"NullFields", @"original" : NSNull.null, @"votes" : NSNull.null, @"locked" : NSNull.null} ],
        @"thumbnails" : @[ @{@"timestamp" : @4.0, @"original" : NSNull.null, @"votes" : NSNull.null, @"locked" : NSNull.null} ]
    });
    CHECK(rNull != nil && rNull.title == nil && rNull.thumbnailTimestamp == nil, "NSNull fields rejected without crash");

    CHECK(DAInstallSettings(), "DAInstallSettings passed exact ABI check");
    CHECK(DAInstallHooks(), "DAInstallHooks passed exact ABI check");

    YTSettingsGroupData *grp = [YTSettingsGroupData new];
    grp.type = 0x70737974; // 'psyt'
    NSArray<NSNumber *> *cats = [grp orderedCategories];
    CHECK([cats containsObject:@(0x64617272)], "DeArrow category added to Tweaks group");
    CHECK([cats containsObject:@(0x686B7462)], "HackerTube category preserved in Tweaks group");

    MockSettingsDelegate *del = [MockSettingsDelegate new];
    YTSettingsSectionItemManager *mgr = [[YTSettingsSectionItemManager alloc] initWithDelegate:del];
    [mgr updateSectionForCategory:0x64617272 withEntry:nil];
    CHECK([del.lastTitle isEqualToString:@"DeArrow"], "Settings section title is DeArrow");
    CHECK(del.lastItems.count == 4, "4 Settings items registered");

    ELMCellNode *cell = [ELMCellNode new];
    ELMImageNode *imgNode = [ELMImageNode new];
    ELMTextNode *durNode = [ELMTextNode new];
    ELMTextNode *titleNode = [ELMTextNode new];
    ELMTextNode *bylineNode = [ELMTextNode new];
    ELMTextNode *badgeNode = [ELMTextNode new];
    durNode.attributedText = Attr(@"3:33", 12.0);
    titleNode.attributedText = Attr(@"Rick Astley - NEVER GONNA GIVE YOU UP (CLICKBAIT!)", 16.0);
    bylineNode.attributedText = Attr(@"Rick Astley · 1.6B views · 15 years ago", 12.0);
    badgeNode.attributedText = Attr(@"New", 11.0);
    [cell addSubnode:imgNode];
    [cell addSubnode:durNode];
    [cell addSubnode:titleNode];
    [cell addSubnode:bylineNode];
    [cell addSubnode:badgeNode];

    UIImage *origClickbaitImg = SolidImage(UIColor.redColor, CGSizeMake(320, 180));
    [imgNode _deliverAsyncDownloadedImage:origClickbaitImg];
    [imgNode downloadImageWithURL:[NSURL URLWithString:@"https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg"]
                      shouldRetry:YES callbackQueue:nil downloadProgress:nil completion:nil];

    for (int i = 0; i < 80; i++) {
        SpinMainRunLoop(0.1);
        if (imgNode.image != origClickbaitImg &&
            ![titleNode.attributedText.string containsString:@"CLICKBAIT"]) {
            break;
        }
    }
    LogLine(@"Live DeArrow title: %@", titleNode.attributedText.string);
    LogLine(@"Live DeArrow thumb size: %.0fx%.0f", imgNode.image.size.width, imgNode.image.size.height);
    CHECK(![titleNode.attributedText.string containsString:@"CLICKBAIT"], "title replaced by live DeArrow API");
    CHECK([bylineNode.attributedText.string containsString:@"Rick Astley ·"], "byline NOT clobbered even with trailing New badge");
    CHECK([durNode.attributedText.string isEqualToString:@"3:33"], "duration NOT clobbered");
    CHECK(imgNode.image != nil && imgNode.image != origClickbaitImg && imgNode.image.size.width > 0, "thumbnail replaced by live DeArrow WebP");

    UIImage *dearrowImg = imgNode.image;
    NSString *dearrowTitle = [titleNode.attributedText.string copy];

    UIImage *lateYouTubeImg = SolidImage(UIColor.blueColor, CGSizeMake(320, 180));
    [imgNode _deliverAsyncDownloadedImage:lateYouTubeImg];
    CHECK(imgNode.image == dearrowImg, "late YouTube async download did NOT overwrite DeArrow thumbnail");

    titleNode.attributedText = Attr(@"Rick Astley - NEVER GONNA GIVE YOU UP (CLICKBAIT!)", 16.0);
    [titleNode controllerDidApplyProperties];
    CHECK([titleNode.attributedText.string isEqualToString:dearrowTitle], "controllerDidApplyProperties re-applied DeArrow title");

    YTSettingsSectionItem *enableItem = del.lastItems[0];
    enableItem.switchBlock(nil, NO);
    SpinMainRunLoop(0.1);
    CHECK([titleNode.attributedText.string containsString:@"CLICKBAIT"], "toggle OFF restored original title");
    CHECK(imgNode.image == lateYouTubeImg, "toggle OFF restored original thumbnail");

    enableItem.switchBlock(nil, YES);
    SpinMainRunLoop(0.1);
    CHECK([titleNode.attributedText.string isEqualToString:dearrowTitle], "toggle ON restored DeArrow title");
    CHECK(imgNode.image == dearrowImg, "toggle ON restored DeArrow thumbnail");

    YTPlayerViewController *player = [YTPlayerViewController new];
    player.contentVideoID = @"dQw4w9WgXcQ";
    (void)[player contentVideoID];
    YTFormattedStringLabel *overlayTitle = [YTFormattedStringLabel new];
    overlayTitle.attributedText = Attr(@"Rick Astley - NEVER GONNA GIVE YOU UP (CLICKBAIT!)", 18.0);
    CHECK([overlayTitle.attributedText.string isEqualToString:dearrowTitle], "watch overlay title replaced");

    YTFormattedStringLabel *otherLabel = [YTFormattedStringLabel new];
    otherLabel.attributedText = Attr(@"Subscribe", 14.0);
    CHECK([otherLabel.attributedText.string isEqualToString:@"Subscribe"], "unrelated label untouched");

    ELMCellNode *otherCell = [ELMCellNode new];
    ELMImageNode *otherImg = [ELMImageNode new];
    [otherCell addSubnode:otherImg];
    [otherCell addSubnode:titleNode];
    [otherImg cachedImageWithURL:[NSURL URLWithString:@"https://i.ytimg.com/vi/yyyyyyyyyyy/hqdefault.jpg"]
                   callbackQueue:nil completion:nil];
    titleNode.attributedText = Attr(@"Recycled Non-DeArrow Video", 16.0);
    [titleNode controllerDidApplyProperties];
    overlayTitle.attributedText = Attr(@"Recycled Unrelated Watch Label", 18.0);
    enableItem.switchBlock(nil, NO);
    SpinMainRunLoop(0.05);
    enableItem.switchBlock(nil, YES);
    SpinMainRunLoop(0.05);
    CHECK([titleNode.attributedText.string isEqualToString:@"Recycled Non-DeArrow Video"], "recycled ELMTextNode not clobbered on toggle");
    CHECK([overlayTitle.attributedText.string isEqualToString:@"Recycled Unrelated Watch Label"], "recycled YTFormattedStringLabel not clobbered on toggle");

    ELMCellNode *shelfFirst = [ELMCellNode new];
    ELMTextNode *shelfHeader = [ELMTextNode new];
    shelfHeader.attributedText = Attr(@"Breaking News Shelf", 20.0);
    ASDisplayNode *firstA = [ASDisplayNode new];
    ELMImageNode *firstImgA = [ELMImageNode new];
    ELMTextNode *firstTxtA = [ELMTextNode new];
    firstTxtA.attributedText = Attr(@"Shelf First Card A", 15.0);
    [firstA addSubnode:firstImgA]; [firstA addSubnode:firstTxtA];

    ASDisplayNode *firstB = [ASDisplayNode new];
    ELMImageNode *firstImgB = [ELMImageNode new];
    ELMTextNode *firstTxtB = [ELMTextNode new];
    firstTxtB.attributedText = Attr(@"Shelf First Card B", 15.0);
    [firstB addSubnode:firstImgB]; [firstB addSubnode:firstTxtB];

    [shelfFirst addSubnode:shelfHeader];
    [shelfFirst addSubnode:firstA];
    [shelfFirst addSubnode:firstB];

    [firstImgA cachedImageWithURL:[NSURL URLWithString:@"https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"]
                    callbackQueue:nil completion:nil];
    SpinMainRunLoop(0.15);
    CHECK([firstTxtA.attributedText.string isEqualToString:dearrowTitle], "shelf card A replaced even when loaded first");
    CHECK([shelfHeader.attributedText.string isEqualToString:@"Breaking News Shelf"], "larger-font shelf header untouched");
    CHECK([firstTxtB.attributedText.string isEqualToString:@"Shelf First Card B"], "shelf card B untouched");

    ELMCellNode *shelf = [ELMCellNode new];
    ASDisplayNode *cardA = [ASDisplayNode new];
    ELMImageNode *imgA = [ELMImageNode new];
    ELMTextNode *txtA = [ELMTextNode new];
    txtA.attributedText = Attr(@"Card A Title", 15.0);
    [cardA addSubnode:imgA]; [cardA addSubnode:txtA];

    ASDisplayNode *cardB = [ASDisplayNode new];
    ELMImageNode *imgB = [ELMImageNode new];
    ELMTextNode *txtB = [ELMTextNode new];
    txtB.attributedText = Attr(@"Card B Unrelated", 15.0);
    [cardB addSubnode:imgB]; [cardB addSubnode:txtB];

    [shelf addSubnode:cardA];
    [shelf addSubnode:cardB];

    [imgB cachedImageWithURL:[NSURL URLWithString:@"https://i.ytimg.com/vi/zzzzzzzzzzz/hqdefault.jpg"]
               callbackQueue:nil completion:nil];
    [imgA cachedImageWithURL:[NSURL URLWithString:@"https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"]
               callbackQueue:nil completion:nil];
    SpinMainRunLoop(0.2);
    CHECK([txtA.attributedText.string isEqualToString:dearrowTitle], "shelf card A title replaced");
    CHECK([txtB.attributedText.string isEqualToString:@"Card B Unrelated"], "shelf card B untouched");

    ELMCellNode *reuse = [ELMCellNode new];
    ELMImageNode *thumb = [ELMImageNode new];
    ELMTextNode *text = [ELMTextNode new];
    [reuse addSubnode:thumb];
    [reuse addSubnode:text];
    NSURL *urlA = [NSURL URLWithString:@"https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"];
    text.attributedText = Attr(@"Original A", 16);
    [thumb cachedImageWithURL:urlA callbackQueue:nil completion:nil];
    CHECK([text.attributedText.string isEqual:dearrowTitle], "cached title bound to A");
    NSAttributedString *originalB = Attr(@"Original B", 16);
    text.attributedText = originalB;
    [text controllerDidApplyProperties];
    CHECK([text.attributedText isEqual:originalB], "new text before B's URL does not borrow A's title");
    [thumb downloadImageWithURL:urlA shouldRetry:YES callbackQueue:nil downloadProgress:nil completion:nil];
    CHECK([text.attributedText isEqual:originalB], "the download for A cannot reclaim B after the cache lookup");
    [thumb cachedImageWithURL:@"https://i.ytimg.com/vi/yyyyyyyyyyy/hqdefault.jpg" callbackQueue:nil completion:nil];
    DASetReplaceTitles(NO);
    DASetReplaceTitles(YES);
    CHECK([text.attributedText isEqual:originalB], "no submission for B leaves B intact across toggles");

    [thumb cachedImageWithURL:urlA callbackQueue:nil completion:nil];
    [thumb cachedImageWithURL:@"https://yt3.ggpht.com/ytc/avatar" callbackQueue:nil completion:nil];
    text.attributedText = Attr(@"Channel name", 16);
    [text controllerDidApplyProperties];
    CHECK([text.attributedText.string isEqual:@"Channel name"], "an avatar cannot retain a video binding");

    for (NSArray<NSAttributedString *> *titles in @[
        @[Attr(@"A view from orbit", 15), originalB],
        @[Attr(@"Original B", 15), originalB],
        @[Attr(@"Original A", 15), Attr(dearrowTitle, 16)],
    ]) {
        ELMCellNode *card = [ELMCellNode new];
        ELMImageNode *image = [ELMImageNode new];
        ELMTextNode *caption = [ELMTextNode new];
        [card addSubnode:image];
        [card addSubnode:caption];
        caption.attributedText = titles[0];
        [image cachedImageWithURL:urlA callbackQueue:nil completion:nil];
        caption.attributedText = titles[1];
        [caption controllerDidApplyProperties];
        [image cachedImageWithURL:@"https://i.ytimg.com/vi/yyyyyyyyyyy/hqdefault.jpg" callbackQueue:nil completion:nil];
        DASetReplaceTitles(NO);
        DASetReplaceTitles(YES);
        CHECK([caption.attributedText isEqual:titles[1]], "B keeps its own attributed title even if it matches A or its replacement");
    }

    text.attributedText = Attr(@"Shared video title", 16);
    [thumb cachedImageWithURL:urlA callbackQueue:nil completion:nil];
    CHECK([text.attributedText.string isEqual:dearrowTitle], "original title learned from the active video");
    ELMCellNode *unbound = [ELMCellNode new];
    [reuse.subnodes removeObject:text];
    [unbound addSubnode:text];
    text.attributedText = Attr(@"Shared video title", 16);
    [text controllerDidApplyProperties];
    CHECK([text.attributedText.string isEqual:@"Shared video title"], "same original as the player does not identify a new card");

    ELMCellNode *row = [ELMCellNode new];
    ASDisplayNode *left = [ASDisplayNode new], *right = [ASDisplayNode new];
    ELMImageNode *leftImage = [ELMImageNode new];
    ELMTextNode *leftTitle = [ELMTextNode new], *rightTitle = [ELMTextNode new];
    leftTitle.attributedText = Attr(@"The view from above", 15);
    rightTitle.attributedText = Attr(@"The next video", 17);
    [left addSubnode:leftImage]; [left addSubnode:leftTitle];
    [right addSubnode:[ELMImageNode new]]; [right addSubnode:rightTitle];
    [row addSubnode:left]; [row addSubnode:right];
    [leftImage cachedImageWithURL:urlA callbackQueue:nil completion:nil];
    CHECK([rightTitle.attributedText.string isEqual:@"The next video"], "filtered title cannot redirect branding to a sibling");

    UIImage *avatarImg = SolidImage(UIColor.greenColor, CGSizeMake(48, 48));
    [imgNode cachedImageWithURL:[NSURL URLWithString:@"https://yt3.ggpht.com/ytc/avatar=s88"]
                  callbackQueue:nil completion:nil];
    [imgNode _deliverAsyncDownloadedImage:avatarImg];
    CHECK(imgNode.image == avatarImg, "recycled node for avatar NOT overwritten by stale DeArrow thumb");

    YTSettingsSectionItem *clearItem = del.lastItems[3];
    CHECK(![clearItem.detailTextBlock() isEqualToString:@"Empty"], "cache non-empty before clear");
    __block BOOL deliveredAfterClear = NO;
    DARequestBrandingForVideoID(@"dQw4w9WgXcQ", ^(DABrandingRecord *record, BOOL error) {
        deliveredAfterClear = record != nil;
    });
    clearItem.selectBlock(nil, 0);
    CHECK([clearItem.detailTextBlock() isEqualToString:@"Empty"], "cache empty after clear");

    uint16_t port = 0;
    CHECK(StartLoopbackBrandingServer(&port, 2) >= 0, "loopback branding server started");
    NSString *localURL = [NSString stringWithFormat:@"http://127.0.0.1:%u/api/branding", port];
    DASetRateLimitForTesting(1, 0.25, localURL);
    __block BOOL gotFirst = NO;
    __block BOOL gotSecond = NO;
    DARequestBrandingForVideoID(@"aaaaaaaaaaa", ^(DABrandingRecord *rec, BOOL netErr) {
        if (!netErr && [rec.title isEqualToString:@"Clean Rollover Title"]) gotFirst = YES;
    });
    DARequestBrandingForVideoID(@"bbbbbbbbbbb", ^(DABrandingRecord *rec, BOOL netErr) {
        if (!netErr && [rec.title isEqualToString:@"Clean Rollover Title"]) gotSecond = YES;
    });
    for (int i = 0; i < 40 && !(gotFirst && gotSecond); i++) {
        SpinMainRunLoop(0.05);
    }
    DASetRateLimitForTesting(90, 60.0, nil);
    CHECK(gotFirst && gotSecond, "queued branding request drained automatically after rate-limit window rollover");

    CHECK(!deliveredAfterClear, "Clear discards branding queued before it, not the next generation");
    LogLine(@"ALL DEARROW SIMULATOR TESTS PASSED!");
    FlushLogAndExit(0);
}

@interface TestSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation TestSceneDelegate
- (void)runTestsNow {
    RunAllTests();
}
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)options {
    (void)session; (void)options;
    if ([scene isKindOfClass:UIWindowScene.class]) {
        self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
        self.window.rootViewController = [UIViewController new];
        [self.window makeKeyAndVisible];
    }
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [self performSelector:@selector(runTestsNow) withObject:nil afterDelay:0.05];
    });
}
@end

@interface TestAppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation TestAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)opts {
    (void)application; (void)opts;
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestAppDelegate.class));
    }
}
