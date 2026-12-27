/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#import "LaunchpadMaster.h"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

typedef struct {
    float m11, m12, m13, m14, m15;
    float m21, m22, m23, m24, m25;
    float m31, m32, m33, m34, m35;
    float m41, m42, m43, m44, m45;
} LPCAColorMatrix;

@interface NSValue (LPCAColorMatrix)
+ (NSValue *)valueWithCAColorMatrix:(LPCAColorMatrix)matrix;
@end

@interface CALayer (LPAllowsGroupBlending)
- (void)setAllowsGroupBlending:(BOOL)flag;
@end

@protocol LPDisplayBridge <NSObject>
- (unsigned int)identifier;
@end

@protocol LPDockBarBridge <NSObject>
- (id)display;
- (float)tileSize;
- (float)distanceTop;
- (float)distanceBottom;
- (long long)barOrientation;
- (CGRect)inBarRect;
@end

@protocol LPItemProgressBridge <NSObject>
- (float)progress;
- (double)progressTotalBytes;
- (double)progressDownloadedBytes;
@end

@interface NSObject (LPStandalonePrivateBridge)
- (BOOL)showsDock;
- (BOOL)axReduceMotion;
- (BOOL)externalMenuIsUp;
- (BOOL)perfLogLaunchPad;
- (BOOL)perfLogWithPerfAnalysisFW;
- (CFStringRef)dragFileFlavor;
- (id)window;
- (id)visibilityController;
- (void)setOverrideShowType:(long long)type;
- (void)removeOverrideShowType:(long long)type;
- (void)forceDockHiddenWithReason:(NSString *)reason;
- (void)removeForceDockHiddenWithReason:(NSString *)reason;
- (id)currentExpandedStack;
- (void)collapse;
- (BOOL)currentOverTileIsTrash;
- (void)injectIntoCoreDragTrackingProcWithMessage:(int)msg window:(unsigned int)wid refCon:(void *)refCon theDrag:(void *)drag;
- (void)injectIntoCoreDragReceiveProcWithWindow:(unsigned int)wid refCon:(void *)refCon theDrag:(void *)drag;
- (id)currentSpaceForDisplay:(unsigned int)displayID;
- (NSString *)uuid;
- (void)closeIfNecessaryImmediate;
- (void)closeIfNecessaryAndDoWorkAfter:(void (^)(void))work;
- (void)tellNCAboutDeletedApp:(NSString *)bundleID;
- (unsigned long long)currentDragContents;
- (BOOL)launchpadDragging;
- (void)setLaunchpadDragging:(BOOL)dragging;
- (BOOL)coreDragIsDragging;
- (void)startDragWithProcess:(void *)psn;
- (void)endDragForcingTrashRedraw:(BOOL)force;
- (long long)mode;
- (void)exit;
- (void)exitAndDoWork:(void (^)(void))work;
- (void)enteringLaunchpad;
- (void)exitingLaunchpad;
- (BOOL)windowManagerIsShowingDesktop;
- (BOOL)windowManagerIsShowingAllWindows;
@end

static int kSpringboardRootProgressContext;
static int kSpringboardSourcesScanningContext;
static int kSpringboardItemObservationContext;
static unsigned long long sTransactionCount = 0;

static NSString *LPFormatByteProgress(double totalBytes, double downloadedBytes, NSString *format) {
    NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
    formatter.countStyle = NSByteCountFormatterCountStyleFile;
    formatter.zeroPadsFractionDigits = YES;
    NSString *dlStr = [formatter stringFromByteCount:(long long)downloadedBytes];
    NSString *totStr = [formatter stringFromByteCount:(long long)totalBytes];
    return [NSString stringWithFormat:format, dlStr, totStr];
}

static BOOL LPObjectConformsToItemContainer(id obj) {
    if (!obj) return NO;
    Protocol *proto = NSProtocolFromString(@"LPItemContainer");
    if (proto && [obj conformsToProtocol:proto]) return YES;
    return [obj isKindOfClass:[LPGroup class]];
}

static BOOL LPObjectConformsToItemProgress(id obj) {
    if (!obj) return NO;
    Protocol *proto = NSProtocolFromString(@"LPItemProgress");
    if (proto && [obj conformsToProtocol:proto]) return YES;
    return [obj respondsToSelector:@selector(progress)] &&
           [obj respondsToSelector:@selector(progressTotalBytes)] &&
           [obj respondsToSelector:@selector(progressDownloadedBytes)];
}

static NSScreen *LPScreenForDisplayID(CGDirectDisplayID displayID) {
    for (NSScreen *screen in [NSScreen screens]) {
        NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
        if (num && [num unsignedIntValue] == displayID) {
            return screen;
        }
    }
    return [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
}

static CGImageRef LPCaptureLiveWallpaperCGImageForDisplay(CGDirectDisplayID displayID) {
    typedef uint32_t (*LPCGSMainConnectionIDFn)(void);
    typedef CFArrayRef (*LPCGSHWCaptureWindowListFn)(uint32_t cid, const uint32_t *list, uint32_t count, uint32_t opts);

    static LPCGSMainConnectionIDFn sMainCID = NULL;
    static LPCGSHWCaptureWindowListFn sCaptureList = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sMainCID = (LPCGSMainConnectionIDFn)dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
        sCaptureList = (LPCGSHWCaptureWindowListFn)dlsym(RTLD_DEFAULT, "CGSHWCaptureWindowList");
    });
    if (!sMainCID || !sCaptureList) return NULL;

    CGRect bounds = CGDisplayBounds(displayID);
    CFArrayRef winList = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!winList) return NULL;

    CGWindowID bestWID = kCGNullWindowID;
    int bestPriority = -1;
    double bestArea = 0.0;

    CFIndex count = CFArrayGetCount(winList);
    for (CFIndex i = 0; i < count; i++) {
        NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(winList, i);
        NSNumber *layerNum = info[(__bridge NSString *)kCGWindowLayer];
        if (!layerNum) continue;
        int layer = [layerNum intValue];
        if (layer > kCGDesktopIconWindowLevel) continue;

        CGRect wBounds = CGRectZero;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(__bridge NSString *)kCGWindowBounds], &wBounds);
        CGRect inter = CGRectIntersection(wBounds, bounds);
        if (CGRectIsEmpty(inter)) continue;
        double area = inter.size.width * inter.size.height;
        if (area < bounds.size.width * bounds.size.height * 0.5) continue;

        NSString *name = info[(__bridge NSString *)kCGWindowName] ?: @"";
        NSString *owner = info[(__bridge NSString *)kCGWindowOwnerName] ?: @"";
        int priority = 0;
        if ([name isEqualToString:@"Wallpaper"] && ([owner isEqualToString:@"WindowManager"] || layer <= -2147483620)) {
            priority = 3; // Exact live WindowManager Wallpaper window (includes Aerial/Motion Graphic/Dynamic wallpapers!)
        } else if ([name hasPrefix:@"Wallpaper"] || [owner containsString:@"Wallpaper"]) {
            priority = 2;
        } else if ([owner isEqualToString:@"Dock"] && layer <= -2147483620) {
            priority = 1;
        }
        if (priority > bestPriority || (priority == bestPriority && area > bestArea)) {
            bestPriority = priority;
            bestArea = area;
            bestWID = [info[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
        }
    }
    CFRelease(winList);

    if (bestWID == kCGNullWindowID || bestPriority <= 0) return NULL;

    // 0x80a00 = exact CGSHWCaptureWindowList flags (nominal resolution, ignore global clip, best quality)
    uint32_t wid = bestWID;
    CFArrayRef captured = sCaptureList(sMainCID(), &wid, 1, 0x80a00);
    if (!captured) return NULL;
    CGImageRef result = NULL;
    if (CFArrayGetCount(captured) > 0) {
        CGImageRef img = (CGImageRef)CFArrayGetValueAtIndex(captured, 0);
        if (img && CGImageGetWidth(img) > 16 && CGImageGetHeight(img) > 16) {
            result = CGImageRetain(img);
        }
    }
    CFRelease(captured);
    return result;
}

static CGImageRef LPLoadWallpaperCGImageForDisplay(CGDirectDisplayID displayID) {
    static NSString *sCachedKey = nil;
    static CGImageRef sCachedImage = NULL;

    // 1. Capture live hardware-composited Wallpaper window first — works for motion graphic / Aerial /
    //    Sequoia / Golden Gate / Dynamic / custom wallpapers on macOS 14–27!
    //    Return raw unfiltered wallpaper so _desktopContainerLayer's exact Apple CAFilters
    //    (gaussianBlur 30 + colorSaturate 1.8 + colorMatrix 0.55/+0.05292) run in native sRGB space.
    CGImageRef liveWallpaper = LPCaptureLiveWallpaperCGImageForDisplay(displayID);
    if (liveWallpaper) {
        return liveWallpaper;
    }

    // 2. Fallback: read Aerial thumbnail from ~/Library/Application Support/com.apple.wallpaper/Store/Index.plist
    NSString *storePath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/com.apple.wallpaper/Store/Index.plist"];
    NSDictionary *store = [NSDictionary dictionaryWithContentsOfFile:storePath];
    if ([store isKindOfClass:[NSDictionary class]]) {
        NSArray *choices = store[@"AllSpacesAndDisplays"][@"Desktop"][@"Content"][@"Choices"];
        if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
            NSData *cfgData = choices[0][@"Configuration"];
            if ([cfgData isKindOfClass:[NSData class]]) {
                id cfg = [NSPropertyListSerialization propertyListWithData:cfgData options:NSPropertyListImmutable format:NULL error:nil];
                if ([cfg isKindOfClass:[NSDictionary class]] && [cfg[@"assetID"] isKindOfClass:[NSString class]]) {
                    NSString *assetID = cfg[@"assetID"];
                    NSString *thumbPath = [NSString stringWithFormat:@"%@/Library/Application Support/com.apple.wallpaper/aerials/thumbnails/%@.png",
                                           NSHomeDirectory(), assetID];
                    if ([[NSFileManager defaultManager] fileExistsAtPath:thumbPath]) {
                        NSImage *thumbImg = [[NSImage alloc] initWithContentsOfFile:thumbPath];
                        CGImageRef cgThumb = [thumbImg CGImageForProposedRect:NULL context:nil hints:nil];
                        if (cgThumb) {
                            return CGImageRetain(cgThumb);
                        }
                    }
                }
            }
        }
    }

    // 3. Fallback: static desktop image URL via NSWorkspace
    NSScreen *screen = LPScreenForDisplayID(displayID);
    if (screen) {
        NSURL *url = [[NSWorkspace sharedWorkspace] desktopImageURLForScreen:screen];
        if (url) {
            BOOL isDir = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&isDir] && isDir) {
                NSArray<NSURL *> *contents = [[NSFileManager defaultManager]
                                              contentsOfDirectoryAtURL:url
                                            includingPropertiesForKeys:nil
                                                               options:NSDirectoryEnumerationSkipsHiddenFiles
                                                                 error:nil];
                NSURL *picked = nil;
                for (NSURL *candidate in contents) {
                    NSString *ext = candidate.pathExtension.lowercaseString;
                    if ([ext isEqualToString:@"heic"] || [ext isEqualToString:@"jpg"] ||
                        [ext isEqualToString:@"jpeg"] || [ext isEqualToString:@"png"] ||
                        [ext isEqualToString:@"tiff"] || [ext isEqualToString:@"tif"]) {
                        picked = candidate;
                        break;
                    }
                }
                url = picked;
            }
            if (url) {
                NSString *cacheKey = url.absoluteString ?: @"";
                if (sCachedImage && [cacheKey isEqualToString:sCachedKey]) {
                    CGImageRetain(sCachedImage);
                    return sCachedImage;
                }
                CGImageRef rawImg = NULL;
                CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
                if (src) {
                    if (CGImageSourceGetCount(src) > 0) {
                        rawImg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
                    }
                    CFRelease(src);
                }
                if (!rawImg) {
                    NSImage *nsImg = [[NSImage alloc] initWithContentsOfURL:url];
                    if (nsImg) {
                        CGImageRef cgImg = [nsImg CGImageForProposedRect:NULL context:nil hints:nil];
                        if (cgImg) rawImg = CGImageRetain(cgImg);
                    }
                }
                if (rawImg) {
                    if (sCachedImage) CGImageRelease(sCachedImage);
                    sCachedImage = CGImageRetain(rawImg);
                    sCachedKey = cacheKey;
                    return rawImg;
                }
            }
        }
    }

    // Fallback: capture desktop wallpaper window layer via CGWindowList if available
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CGRect bounds = CGDisplayBounds(displayID);
    CFArrayRef winList = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (winList) {
        CGWindowID wallpaperWID = kCGNullWindowID;
        CFIndex count = CFArrayGetCount(winList);
        for (CFIndex i = 0; i < count; i++) {
            NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(winList, i);
            NSString *owner = info[(__bridge NSString *)kCGWindowOwnerName];
            NSNumber *layerNum = info[(__bridge NSString *)kCGWindowLayer];
            if (layerNum && [layerNum intValue] <= kCGDesktopIconWindowLevel &&
                ([owner isEqualToString:@"Window Server"] || [owner isEqualToString:@"Dock"] || [owner isEqualToString:@"WallpaperAgent"])) {
                CGRect wBounds = CGRectZero;
                CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(__bridge NSString *)kCGWindowBounds], &wBounds);
                if (CGRectIntersectsRect(wBounds, bounds) && wBounds.size.width >= bounds.size.width * 0.5) {
                    wallpaperWID = [info[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
                    break;
                }
            }
        }
        CFRelease(winList);
        if (wallpaperWID != kCGNullWindowID) {
            typedef CGImageRef (*CGWindowListCreateImageFn)(CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption);
            static CGWindowListCreateImageFn sCreateImg = NULL;
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                sCreateImg = (CGWindowListCreateImageFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
            });
            if (sCreateImg) {
                CGImageRef captured = sCreateImg(bounds,
                                                 kCGWindowListOptionIncludingWindow,
                                                 wallpaperWID,
                                                 kCGWindowImageDefault);
                if (captured) return captured;
            }
        }
    }
#pragma clang diagnostic pop
    return NULL;
}

static void LPEncodeLayerTreeToFile(CALayer *layer, const char *path) {
    if (!layer || !path) return;
    typedef void (*CAEncodeFn)(CALayer *, const char *);
    static CAEncodeFn sFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFn = (CAEncodeFn)dlsym(RTLD_DEFAULT, "CAEncodeLayerTreeToFile");
    });
    if (sFn) sFn(layer, path);
}

@implementation Springboard

- (BOOL)showsDock {
    return NO;
}

- (void)start {
    [self setDeferLayout:NO];
    [self layout];
}

- (id)init {
    if ((self = [super init])) {
        static dispatch_once_t sInitOnce;
        dispatch_once(&sInitOnce, ^{
            gEyeCandyShowBorders = LPDockPrefBool(@"eyecandy-show-borders", NO);
            gSpringboardReverseScrollGesture = LPDockPrefBool(@"springboard-reverse-scroll-gesture", YES);
            gShowDeleteBadges = YES;
            int cols = LPDockPrefInt(@"springboard-columns", 7);
            if (cols > 100) cols = 100;
            if (cols < 2) cols = 2;
            gSpringboardColumns = (NSUInteger)cols;
            int rows = LPDockPrefInt(@"springboard-rows", 5);
            if (rows > 100) rows = 100;
            if (rows < 2) rows = 2;
            gSpringboardRows = (NSUInteger)rows;
        });

        _layer = [[CALayer alloc] init];
        [_layer setEventDelegate:self];
        [_layer setDelegate:(id<CALayerDelegate>)self];

        _desktopContainerLayer = [[CALayer alloc] init];
        [_layer insertSublayer:_desktopContainerLayer atIndex:0];

        // Exact Apple Dock Launchpad desktop backdrop filters:
        // 1) Gaussian blur radius 30, inputHardEdges = YES
        // 2) Color saturate amount 1.8
        // 3) Color matrix darkening: RGB * 0.55 + 0.05292, A = 1.0
        Class caFilterClass = NSClassFromString(@"CAFilter");
        NSMutableArray *filters = [NSMutableArray arrayWithCapacity:3];
        if (caFilterClass) {
            id blurFilter = [caFilterClass filterWithType:@"gaussianBlur"];
            if (blurFilter) {
                [blurFilter setValue:@YES forKey:@"inputHardEdges"];
                [blurFilter setValue:@30 forKey:@"inputRadius"];
                [filters addObject:blurFilter];
            }
            id satFilter = [caFilterClass filterWithType:@"colorSaturate"];
            if (satFilter) {
                [satFilter setValue:@1.8 forKey:@"inputAmount"];
                [filters addObject:satFilter];
            }
            id matrixFilter = [caFilterClass filterWithType:@"colorMatrix"];
            if (matrixFilter && [NSValue respondsToSelector:@selector(valueWithCAColorMatrix:)]) {
                LPCAColorMatrix cm = {
                    0.55f, 0.0f,  0.0f,  0.0f, 0.05292f,
                    0.0f,  0.55f, 0.0f,  0.0f, 0.05292f,
                    0.0f,  0.0f,  0.55f, 0.0f, 0.05292f,
                    0.0f,  0.0f,  0.0f,  1.0f, 0.0f
                };
                NSValue *cmVal = [NSValue valueWithCAColorMatrix:cm];
                [matrixFilter setValue:cmVal forKey:@"inputColorMatrix"];
                [filters addObject:matrixFilter];
            }
        }
        _desktopFilters = [filters copy];

        CGRect screenBounds = [self totalScreenBounds];
        unsigned int conn = (gDockGlobals && [gDockGlobals respondsToSelector:@selector(dockConnection)])
            ? [gDockGlobals dockConnection] : 0;
        unsigned int disp = [self display];
        _window = [[WALayerKitWindow alloc] initWithFrame:screenBounds
                                               connection:conn
                                                  display:disp
                                                     tags:0x400
                                                    level:20];

        [(WALayerKitWindow *)_window installWallpaperLayer:_desktopContainerLayer];
        float scaleFactor = LPDisplayScaleFactor(disp);
        _springboard = [[ECSBSpringboard alloc] initWithHandler:self
                                          numberOfRowsPerPage:gSpringboardRows
                                       numberOfColumnsPerPage:gSpringboardColumns
                                                  scaleFactor:scaleFactor
                                                    layoutRTL:gRightToLeft];
        [_springboard setSupportsGroups:YES];
        [_springboard setPagerControlVisibility:2];
        [[_springboard layer] setOpacity:1.0f];

        int zoomStyle = LPDockPrefInt(@"springboard-zoom-style", 0);
        if ([[_springboard layer] respondsToSelector:@selector(setZoomStyle:)]) {
            [(ECSBLayer *)[_springboard layer] setZoomStyle:(long long)zoomStyle];
        }
        [_layer addSublayer:[_springboard layer]];

        _deferLayout = YES;

        NSString *clsName = NSStringFromClass([self class]);
        __weak Springboard *weakSelf = self;
        _debugDumpNotification = [[NSNotificationCenter defaultCenter]
            addObserverForName:@"DEBUG_DUMP"
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        Springboard *strongSelf = weakSelf;
                        if (!strongSelf) return;
                        NSString *dump = [strongSelf debugDump];
                        NSString *dir = note.userInfo[@"path"];
                        if (dir) {
                            NSString *valPath = [dir stringByAppendingPathComponent:
                                                 [NSString stringWithFormat:@"%@Values.txt", clsName]];
                            [dump writeToFile:valPath atomically:NO encoding:NSUTF8StringEncoding error:nil];
                            CALayer *sbLayer = [strongSelf->_springboard layer];
                            if (sbLayer) {
                                NSString *caarPath = [dir stringByAppendingPathComponent:
                                                      [NSString stringWithFormat:@"%@Dump.caar", clsName]];
                                LPEncodeLayerTreeToFile(sbLayer, caarPath.UTF8String);
                            }
                        }
                    }];
    }
    return self;
}

- (void)dealloc {
    if (_rootPage) {
        [_rootPage removeObserver:self forKeyPath:@"progress" context:&kSpringboardRootProgressContext];
    }
    [self orderWindowOn:NO];
}

- (void)activate {
    [self _setupApplicationSources:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_desktopPictureChanged:)
                                                 name:@"desktoppicturechanged"
                                               object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(_desktopPictureChanged:)
                                                               name:NSWorkspaceActiveSpaceDidChangeNotification
                                                             object:nil];
}

- (void)invalidate {
    if (_debugDumpNotification) {
        [[NSNotificationCenter defaultCenter] removeObserver:_debugDumpNotification];
        _debugDumpNotification = nil;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self name:@"desktoppicturechanged" object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self
                                                                  name:NSWorkspaceActiveSpaceDidChangeNotification
                                                                object:nil];
}

- (id)debugDump {
    NSMutableString *str = [NSMutableString stringWithCapacity:0];
    [str appendFormat:
        @"iconSize: %lu\nminiIconSize: %lu\ndeferLayout: %s\ngesturing: %s\ngestureType: %ld\n"
        @"visibility: %f\nvisible: %s\nautoHideWasEnabled: %s\nforcedDockWindowToShow: %s\n"
        @"lastEventShouldBeHandledByDock: %s\neditCancelled: %s\nappAnimatingIn: %s\n"
        @"scanningComplete: %s\nrebuildingModel: %s\ndragInDock: %s\ndragEnteredDock: %s\n"
        @"desktopStale: %s\nresumedDownloadingApp: %s\nsearching: %s\nensuringSize: %s\n"
        @"forcedDockHidden: %s\n",
        (unsigned long)_iconSize,
        (unsigned long)_miniIconSize,
        _deferLayout ? "true" : "false",
        _gesturing ? "true" : "false",
        (long)_gestureType,
        (double)_visibility,
        _visible ? "true" : "false",
        _autoHideWasEnabled ? "true" : "false",
        _forcedDockWindowToShow ? "true" : "false",
        _lastEventShouldBeHandledByDock ? "true" : "false",
        _editCancelled ? "true" : "false",
        _appAnimatingIn ? "true" : "false",
        _scanningComplete ? "true" : "false",
        _rebuildingModel ? "true" : "false",
        _dragInDock ? "true" : "false",
        _dragEnteredDock ? "true" : "false",
        _desktopStale ? "true" : "false",
        _resumedDownloadingApp ? "true" : "false",
        _searching ? "true" : "false",
        _ensuringSize ? "true" : "false",
        _forcedDockHidden ? "true" : "false"];
    [str appendFormat:@"window: %@\nwindowIsOrderedOn: %s\n",
        [_window description],
        _windowIsOrderedOn ? "true" : "false"];
    [str appendFormat:@"layout: %@\n", [_appLayout debugDump]];
    return str;
}

- (id)modalEventLayer {
    return _layer;
}

- (BOOL)handlesModalDragEvents {
    return YES;
}

- (void)modalEventProcessed {
    BOOL isVis = (_visible != 0);
    if (gDockGlobals && [gDockGlobals respondsToSelector:@selector(setSpringboardIsCapturingEvents:)]) {
        [gDockGlobals setSpringboardIsCapturingEvents:isVis];
    }
    gActiveSpringboard = isVis ? self : nil;
}

- (void)setVisibility:(float)arg1 {
    if (_visibility != arg1) {
        _visibility = arg1;
        _deferLayout = NO;
    }
}

- (void)_showSpotlightBasedLaunchpad {
    // Standalone Launchpad Revived: NEVER redirect to SpotlightPlus!
    // Always run real Launchpad.
}

- (void)showForReason:(long long)arg1 {
    if ([_appManager respondsToSelector:@selector(syncSiriAIEnablementIfNeeded)]) {
        [_appManager performSelector:@selector(syncSiriAIEnablementIfNeeded)];
    }
    NSString *reason = [NSString stringWithFormat:@"show for %@", @(arg1)];
    [self setVisible:YES reason:reason];
}

- (void)dismissForReason:(long long)arg1 {
    NSString *reason = [NSString stringWithFormat:@"dismiss for %@", @(arg1)];
    [self setVisible:NO reason:reason];
}

- (void)toggleForReason:(long long)arg1 {
    char slow = [self _shouldUseSlowMotionAnimations];
    [self toggleForReason:arg1 slow:slow];
}

- (void)toggleForReason:(long long)arg1 slow:(char)arg2 {
    BOOL nextVisible = ![self visible];
    if (nextVisible && [_appManager respondsToSelector:@selector(syncSiriAIEnablementIfNeeded)]) {
        [_appManager performSelector:@selector(syncSiriAIEnablementIfNeeded)];
    }
    NSString *reason = [NSString stringWithFormat:@"toggle for %@", @(arg1)];
    [self setVisible:nextVisible slow:(arg2 != 0) reason:reason];
}

- (char)_shouldUseSlowMotionAnimations {
    BOOL allowed = (gDockGlobals && [gDockGlobals respondsToSelector:@selector(slowMotionAllowed)])
        ? [gDockGlobals slowMotionAllowed] : YES;
    if (!allowed) return 0;
    return [ECModalEventController shiftKeyDown] ? 1 : 0;
}

- (void)setVisible:(BOOL)arg1 reason:(id)arg2 {
    char slow = [self _shouldUseSlowMotionAnimations];
    [self setVisible:arg1 slow:(slow != 0) reason:arg2];
}

- (BOOL)editing {
    return [_springboard editing];
}

- (void)setEditing:(BOOL)arg1 {
    [_springboard setEditing:arg1];
}

- (BOOL)deleting {
    return [_springboard deleting];
}

- (void)setDeleting:(BOOL)arg1 {
    [_springboard setDeleting:arg1];
}

- (BOOL)dragging {
    return [_springboard dragging];
}

- (BOOL)searching {
    return _searching != 0;
}

- (id)gameResults {
    NSMutableArray *results = [NSMutableArray array];
    Class runnableClass = [LPRunnable class];
    [_rootPage iterateChildren:^(LPItem *item) {
        if ([item isGame]) {
            if ([item isKindOfClass:runnableClass]) {
                if (![(LPRunnable *)item notFound]) {
                    [results addObject:item];
                }
            } else {
                [results addObject:item];
            }
        }
    }];
    return results;
}

- (unsigned int)display {
    if (gDockBar && [gDockBar respondsToSelector:@selector(display)]) {
        id<LPDisplayBridge> disp = [(id<LPDockBarBridge>)gDockBar display];
        if (disp && [disp respondsToSelector:@selector(identifier)]) {
            unsigned int ident = [disp identifier];
            if (ident != 0) return ident;
        }
    }
    // Use the display containing the mouse cursor, or main display
    NSPoint mouseLoc = [NSEvent mouseLocation];
    for (NSScreen *screen in [NSScreen screens]) {
        if (NSPointInRect(mouseLoc, screen.frame)) {
            NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
            if (num) return [num unsignedIntValue];
        }
    }
    return CGMainDisplayID();
}

- (CGRect)totalScreenBounds {
    return CGDisplayBounds([self display]);
}

- (id)allApps {
    NSMutableArray *apps = [NSMutableArray arrayWithCapacity:0];
    [_rootPage iterateChildren:^(LPItem *item) {
        LPItem *target = item;
        if ([item isDownloadingApp]) {
            target = [(LPDownloadingApp *)item representedRunnable];
        }
        if ([target isApp]) {
            [apps addObject:target];
        }
    }];
    return apps;
}

- (BOOL)layoutRTL {
    return [_springboard layoutRTL];
}

- (void)setLayoutRTL:(BOOL)arg1 {
    [_springboard setLayoutRTL:arg1];
}

- (id)flyWindow {
    return [self containerWindow];
}

- (unsigned int)axGenerationCount {
    return _axGenerationCount;
}

- (id)axObserverStore {
    if (!_axObserverStore) {
        _axObserverStore = [[ECAXObserverStoreWrapper alloc] init];
    }
    return _axObserverStore;
}

- (void)_applyDesktopFilters {
    // Exact original Dock Springboard::_applyDesktopFilters — runs Apple's CAFilter chain
    // (gaussianBlur 30 hardEdges + colorSaturate 1.8 + colorMatrix 0.55/+0.05292) natively in sRGB space.
    [_desktopContainerLayer setMasksToBounds:YES];
    [_desktopContainerLayer setShouldRasterize:YES];
    [_desktopContainerLayer setRasterizationScale:LPDisplayScaleFactor([self display])];
    [_desktopContainerLayer setFilters:_desktopFilters];
}

- (float)backgroundBlurRadius:(BOOL)arg1 {
    return arg1 ? 4.0f : 12.0f;
}

- (BOOL)groupShown {
    return [_springboard groupShown];
}

- (void)setGroupShown:(BOOL)arg1 {
    [_springboard setGroupShown:arg1];
}

- (BOOL)filtersWithExcludeList {
    return NO;
}

- (void)orderWindowOn:(BOOL)arg1 {
    _windowIsOrderedOn = arg1 ? 1 : 0;
    [_window orderImmediate:(arg1 ? 1 : 0) otherWindow:0 with:NULL];
}

- (void)_showGamesGroup {
    LPGroup *gamesGroup = [_appLayout groupForKind:1];
    if (!gamesGroup) return;
    ECSBItem *item = [_springboard itemForClientItem:gamesGroup];
    if (!item) return;
    ECSBItemLayer *itemLayer = [item itemLayer];
    if (!itemLayer || ![itemLayer isGroupItem]) return;
    ECSBGroupItemLayer *groupItemLayer = (ECSBGroupItemLayer *)itemLayer;
    if ([groupItemLayer group] && ![groupItemLayer groupShown]) {
        id parentPage = [gamesGroup parentPage];
        ECSBItem *pageItem = [_springboard itemForClientItem:parentPage];
        if ([pageItem isKindOfClass:[ECSBPageItem class]]) {
            ECSBPage *page = [(ECSBPageItem *)pageItem page];
            ECSBPager *pager = [[self ecspringboard] pager];
            [pager showGroupForItemLayer:groupItemLayer onPage:page selectingFirstItem:YES];
        }
    }
}

- (void)_desktopPictureChanged:(id)arg1 {
    NSNotification *note = (NSNotification *)arg1;
    NSDictionary *info = [note userInfo];
    if (!info || !info[@"did"]) {
        // NSWorkspaceActiveSpaceDidChangeNotification or generic wallpaper change
        [self updateDesktopImages];
        return;
    }
    unsigned int disp = [self display];
    NSString *uuid = info[@"uuid"];
    unsigned long long did = [info[@"did"] unsignedLongLongValue];
    if (did == (unsigned long long)disp) {
        if (gSpaces && [gSpaces respondsToSelector:@selector(currentSpaceForDisplay:)]) {
            id curSpace = [gSpaces currentSpaceForDisplay:disp];
            if ([[curSpace uuid] isEqualToString:uuid]) {
                [self updateDesktopImages];
            }
        } else {
            [self updateDesktopImages];
        }
    }
}

- (void)_launchRunnable:(id)arg1 withImageRect:(CGRect)arg2 withEvent:(id)arg3 {
    LPRunnable *runnable = arg1;
    (void)arg3;
    if (!runnable) return;
    id icon = [runnable icon];
    [runnable resolveURLFromBookMark:YES url:^(NSURL *url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self _refreshItem:runnable property:@"notFound"];
            if (url && ![runnable notFound]) {
                CGRect toFrame = CGRectZero;
                if ([self handleRunnableOpen:runnable atURL:url fromFrame:arg2 toFrame:&toFrame]) {
                    [runnable setRecentlyAdded:NO];
                    [self->_springboard setValue:@NO forKey:@"recentlyAdded" ofItem:runnable];
                    if (icon) {
                        WALayerKitWindow *win = [self containerWindow];
                        CGRect localToFrame = win ? [win convertRectFromGlobal:toFrame] : CGRectZero;
                        [self performOpenAnimationForRunnable:runnable withImage:icon atFrame:arg2 toFrame:localToFrame];
                    }
                    [self setVisible:NO reason:@"launch runnable in Springboard superclass"];
                }
            }
        });
    }];
}

- (void)prepareForEnterAnimation {
    CALayer *sbLayer = [_springboard layer];
    CATransform3D enterScale = CATransform3DMakeScale(1.05, 1.05, 1.0);

    [_springboard setEditing:NO];
    [_springboard setDeleting:NO];

    if (gDockGlobals && [gDockGlobals respondsToSelector:@selector(externalMenuIsUp)] && [gDockGlobals externalMenuIsUp]) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(),
                                             CFSTR("com.apple.HIToolbox.cancelMenuTrackingNotification"),
                                             NULL, NULL, true);
    }
    if (gDockBar && [gDockBar respondsToSelector:@selector(currentExpandedStack)]) {
        id stack = [gDockBar currentExpandedStack];
        if (stack && [stack respondsToSelector:@selector(collapse)]) {
            [stack collapse];
        }
    }

    [[ECModalEventController sharedController] addHandler:self externalEventSource:YES usingMouseHysteresis:YES];

    if (gDockGlobals && [gDockGlobals respondsToSelector:@selector(setSpringboardIsCapturingEvents:)]) {
        [gDockGlobals setSpringboardIsCapturingEvents:YES];
    }
    gActiveSpringboard = self;

    [_desktopLayer removeFromSuperlayer];
    _desktopLayer = [self _newDesktopLayer];
    if ([_window respondsToSelector:@selector(_syncMenuBarCoverWallpaper)]) {
        [(id)_window performSelector:@selector(_syncMenuBarCoverWallpaper)];
    }
    [self layout];

    BOOL disabled = ECDisableActionsBegin();
    [_layer removeAllAnimations];
    [sbLayer removeAllAnimations];
    [self _applyDesktopFilters];

    CGRect dispBounds = CGDisplayBounds([self display]);
    [[[self containerWindow] layer] insertSublayer:_layer atIndex:0];
    [_desktopContainerLayer insertSublayer:_desktopLayer atIndex:0];
    [_desktopContainerLayer setFrame:CGRectMake(0, 0, dispBounds.size.width, dispBounds.size.height)];
    [_layer setOpacity:0.0f];
    if (@available(macOS 26.0, *)) _desktopContainerLayer.opacity = 0.0f;
    if ([_window respondsToSelector:@selector(setMenuBarCoverOpacity:animated:duration:timingFunction:)]) {
        [(id)_window setMenuBarCoverOpacity:0.0f animated:NO duration:0.0 timingFunction:nil];
    }

    BOOL reduceMotion = (gDockGlobals && [gDockGlobals respondsToSelector:@selector(axReduceMotion)])
        ? [gDockGlobals axReduceMotion]
        : [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
    if (!reduceMotion) {
        if (![_springboard groupShown]) {
            [sbLayer setTransform:enterScale];
        } else {
            CALayer *groupLayer = [[[_springboard pager] shownGroup] layer];
            if (groupLayer) {
                [groupLayer removeAllAnimations];
                [groupLayer setTransform:enterScale];
                [sbLayer setTransform:CATransform3DMakeScale(0.95, 0.95, 1.0)];
            }
        }
    }

    ECDisableActionsEnd(disabled);
    [CATransaction flush];
}

- (void)performEnterAnimation:(BOOL)arg1 {
    CALayer *sbLayer = [_springboard layer];
    _openCount += 1;

    double duration;
    if (arg1) {
        duration = 5.0;
    } else {
        float defaultDur = _appAnimatingIn ? 1.0f : (float)[CATransaction animationDuration];
        duration = (double)LPDockPrefFloat(@"springboard-show-duration", defaultDur);
    }

    [CATransaction setAnimationDuration:duration];
    CAMediaTimingFunction *enterTiming = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    [CATransaction setAnimationTimingFunction:enterTiming];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
    }];

    [_layer setOpacity:1.0f];
    if (@available(macOS 26.0, *)) _desktopContainerLayer.opacity = 1.0f;
    if ([_window respondsToSelector:@selector(setMenuBarCoverOpacity:animated:duration:timingFunction:)]) {
        [(id)_window setMenuBarCoverOpacity:1.0f animated:YES duration:duration timingFunction:enterTiming];
    }

    BOOL reduceMotion = (gDockGlobals && [gDockGlobals respondsToSelector:@selector(axReduceMotion)])
        ? [gDockGlobals axReduceMotion]
        : [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
    if (!reduceMotion) {
        if (![_springboard groupShown]) {
            [sbLayer setTransform:CATransform3DIdentity];
        } else {
            CALayer *groupLayer = [[[_springboard pager] shownGroup] layer];
            if (groupLayer) {
                [groupLayer setTransform:CATransform3DIdentity];
            }
        }
    }

    [CATransaction commit];

    double savedDur = ECGetAnimationDuration();
    ECSetAnimationDuration(duration);
    [WAWindow setSafeApertureOverride:0.0 force:0];
    ECSetAnimationDuration(savedDur);
}

- (void)performExitAnimation:(BOOL)arg1 {
    CALayer *sbLayer = [_springboard layer];
    double duration;
    if (arg1) {
        duration = 5.0;
    } else {
        float defaultDur = (float)[CATransaction animationDuration];
        duration = (double)LPDockPrefFloat(@"springboard-hide-duration", defaultDur);
    }

    [CATransaction setAnimationDuration:duration];
    CAMediaTimingFunction *exitTiming = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [CATransaction setAnimationTimingFunction:exitTiming];

    unsigned int capturedOpenCount = _openCount;
    CALayer *capturedDesktopLayer = _desktopLayer;

    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        [self _cleanupAfterExitAnimation:capturedDesktopLayer openCount:capturedOpenCount];
    }];

    BOOL reduceMotion = (gDockGlobals && [gDockGlobals respondsToSelector:@selector(axReduceMotion)])
        ? [gDockGlobals axReduceMotion]
        : [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
    if (!reduceMotion) {
        CATransform3D exitScale = CATransform3DMakeScale(1.05, 1.05, 1.0);
        if (![_springboard groupShown]) {
            [sbLayer setTransform:exitScale];
        } else {
            ECSBPager *pager = [_springboard pager];
            if (pager) {
                CALayer *groupLayer = [[pager shownGroup] layer];
                if (groupLayer) {
                    [groupLayer setTransform:exitScale];
                }
            }
        }
    }

    [_layer setOpacity:0.0f];
    if (@available(macOS 26.0, *)) _desktopContainerLayer.opacity = 0.0f;
    if ([_window respondsToSelector:@selector(setMenuBarCoverOpacity:animated:duration:timingFunction:)]) {
        [(id)_window setMenuBarCoverOpacity:0.0f animated:YES duration:duration timingFunction:exitTiming];
    }
    [CATransaction commit];

    double savedDur = ECGetAnimationDuration();
    ECSetAnimationDuration(duration);
    [WAWindow setSafeApertureOverride:1.0 force:0];
    ECSetAnimationDuration(savedDur);

    [self _cleanupBeforeExitAnimation];
    _desktopLayer = nil;
}

- (void)cleanupAfterExitAnimation {
    [self _cleanupAfterExitAnimation:_desktopLayer openCount:_openCount];
    _desktopLayer = nil;
}

- (void)_cleanupBeforeExitAnimation {
    [[ECModalEventController sharedController] removeHandler:self];
    if (gDockGlobals && [gDockGlobals respondsToSelector:@selector(setSpringboardIsCapturingEvents:)]) {
        [gDockGlobals setSpringboardIsCapturingEvents:NO];
    }
    gActiveSpringboard = nil;
    [_springboard setEditing:NO];
    [_springboard setDeleting:NO];
}

- (void)cleanupBeforeExitAnimation {
    [self _cleanupBeforeExitAnimation];
}

- (void)_cleanupAfterExitAnimation:(id)arg1 openCount:(unsigned int)arg2 {
    CALayer *desktopLayer = arg1;
    (void)arg2;

    BOOL disabled = ECDisableActionsBegin();
    CALayer *sbLayer = [_springboard layer];
    [sbLayer setTransform:CATransform3DIdentity];

    if (!_visible) {
        ECTextInputLayer *searchLayer = [(ECSBLayer *)sbLayer searchTextInputLayer];
        if (searchLayer) {
            [searchLayer setStringValue:@""];
            [searchLayer setHasFocus:NO];
            [searchLayer setTextFieldActive:NO];
        }
        if ([_springboard filtering]) {
            [_springboard clearFilteredItems];
        }
        [_layer removeFromSuperlayer];
        if (gDragController && [gDragController respondsToSelector:@selector(setLaunchpadDragging:)]) {
            [gDragController setLaunchpadDragging:NO];
        }
    }

    [desktopLayer removeFromSuperlayer];
    ECDisableActionsEnd(disabled);
}

- (void)_enterExitAnimation:(BOOL)arg1 slow:(BOOL)arg2 {
    if (arg1) {
        [self prepareForEnterAnimation];
        [self performEnterAnimation:arg2];
    } else {
        [self performExitAnimation:arg2];
    }
}

- (id)_newDesktopLayer {
    CGDirectDisplayID disp = [self display];
    CGRect bounds = CGDisplayBounds(disp);
    CALayer *layer = nil;

    CGImageRef wallpaperImg = LPLoadWallpaperCGImageForDisplay(disp);
    if (wallpaperImg) {
        layer = [CALayer layer];
        layer.contents = (__bridge id)wallpaperImg;
        layer.contentsGravity = kCAGravityResizeAspectFill;
        layer.masksToBounds = YES;
        CGImageRelease(wallpaperImg);
    }

    if (!layer) {
        // Exact Dock fallback radial gradient layer
        CAGradientLayer *grad = [CAGradientLayer layer];
        grad.type = kCAGradientLayerRadial;
        grad.startPoint = CGPointMake(0.5, 0.6);
        grad.endPoint = CGPointMake(1.2, 1.5);
        CGColorRef c1 = CGColorCreateGenericRGB(0.251, 0.254, 0.284, 1.0);
        CGColorRef c2 = CGColorCreateGenericRGB(0.132, 0.132, 0.147, 1.0);
        grad.colors = @[(__bridge id)c1, (__bridge id)c2];
        CGColorRelease(c1);
        CGColorRelease(c2);
        layer = grad;
    }

    [layer setFrame:CGRectMake(0.0, 0.0, bounds.size.width, bounds.size.height)];
    return layer;
}

- (void)layout {
    WALayerKitWindow *win = [self containerWindow];
    if (!win || _deferLayout) return;

    CGRect totalBounds = [self totalScreenBounds];
    CGRect localBounds = [win convertRectFromGlobal:totalBounds];

    unsigned long long iconSize = 128;
    unsigned long long miniIconSize = 32;

    BOOL disabled = ECDisableActionsBegin();
    [_layer setFrame:localBounds];

    float tileSize = 0.0f;
    float distTop = 0.0f;
    float distBottom = 0.0f;
    long long barOrientation = 0;
    if (gDockBar) {
        id<LPDockBarBridge> dockBar = (id<LPDockBarBridge>)gDockBar;
        if ([dockBar respondsToSelector:@selector(tileSize)]) tileSize = [dockBar tileSize];
        if ([dockBar respondsToSelector:@selector(distanceTop)]) distTop = [dockBar distanceTop];
        if ([dockBar respondsToSelector:@selector(distanceBottom)]) distBottom = [dockBar distanceBottom];
        if ([dockBar respondsToSelector:@selector(barOrientation)]) barOrientation = [dockBar barOrientation];
    }
    double dockExtent = (double)ceilf(distTop + tileSize + distBottom);

    double sbWidth = localBounds.size.width;
    double sbHeight = localBounds.size.height;
    CGRect sbFrame;
    double layoutWidth = sbWidth;
    double layoutHeight = sbHeight;

    if (![self showsDock]) {
        sbFrame = CGRectMake(0.0, 30.0, sbWidth, sbHeight - 30.0);
        layoutHeight = sbFrame.size.height;
    } else if (barOrientation == 2 || barOrientation == 1) {
        // Left or Right Dock
        sbFrame = CGRectMake(0.0, 30.0, sbWidth, sbHeight - 30.0);
        layoutWidth = sbWidth - dockExtent;
        layoutHeight = sbFrame.size.height;
    } else {
        // Bottom Dock (barOrientation == 0)
        double bottomInset = dockExtent + 30.0;
        sbFrame = CGRectMake(0.0, bottomInset, sbWidth, sbHeight - bottomInset);
        layoutHeight = sbFrame.size.height;
    }

    CALayer *sbLayer = [_springboard layer];
    CATransform3D existingTransform = sbLayer ? [sbLayer transform] : CATransform3DIdentity;
    if (!CATransform3DEqualToTransform(existingTransform, CATransform3DIdentity)) {
        [sbLayer setTransform:CATransform3DIdentity];
        [sbLayer setFrame:sbFrame];
        [sbLayer setTransform:existingTransform];
    } else {
        [sbLayer setFrame:sbFrame];
    }

    double colUnit = floor(layoutWidth / (double)(gSpringboardColumns * 2 + 1));
    double remHeight = floor(layoutHeight - (double)gSpringboardRows * (colUnit + 40.0));
    double horizMargin = floor(colUnit * 0.5);
    if (horizMargin < 90.0) horizMargin = 90.0;

    double topMargin = floor(remHeight * 0.15);
    if (topMargin < 35.0) topMargin = 35.0;

    double bottomMargin = floor(remHeight * 0.25);
    if (bottomMargin < 35.0) bottomMargin = 35.0;

    double leftMargin = horizMargin;
    double rightMargin = horizMargin;
    if ([self showsDock]) {
        if (barOrientation == 1) {
            leftMargin = dockExtent + horizMargin;
        } else if (barOrientation == 2) {
            rightMargin = dockExtent + horizMargin;
        }
    }

    [_springboard setLeftMargin:leftMargin];
    [_springboard setRightMargin:rightMargin];
    [_springboard setTopMargin:topMargin];
    [_springboard setBottomMargin:bottomMargin];
    [_springboard layout];

    if ([_loadingLayer superlayer] != nil) {
        CGSize pref = [_loadingLayer preferredFrameSize];
        double cx = (double)(int)((localBounds.size.width * 0.5 + localBounds.origin.x) - pref.width * 0.5);
        double cy = ceil(CGRectGetHeight(localBounds) * 0.5 - pref.height * 0.5);
        CGRect containerRect = CGRectMake(cx, cy, ceil(pref.width), ceil(pref.height));
        [_loadingContainerLayer setFrame:containerRect];
        [_loadingLayer setFrame:_loadingContainerLayer ? [_loadingContainerLayer bounds] : CGRectZero];
    }

    long long zoomStyle = [sbLayer respondsToSelector:@selector(zoomStyle)] ? [(ECSBLayer *)sbLayer zoomStyle] : 0;
    double zoomFactor = [self getZoomFactorFromPrefs];
    float scaleFactor = LPDisplayScaleFactor([self display]);

    [ECSBSpringboard calculateIconSize:&iconSize
                          miniIconSize:&miniIconSize
                             forBounds:sbFrame
                        andScaleFactor:scaleFactor
                       usingLeftMargin:leftMargin
                           rightMargin:rightMargin
                             topMargin:topMargin
                          bottomMargin:bottomMargin
                             zoomStyle:zoomStyle
                            zoomFactor:zoomFactor
                      withNumberOfRows:gSpringboardRows
                            andColumns:gSpringboardColumns];

    if (iconSize > 512) iconSize = 512;
    if (miniIconSize > 128) miniIconSize = 128;

    ECDisableActionsEnd(disabled);

    if (_iconSize != iconSize || _miniIconSize != miniIconSize) {
        BOOL wasUnset = (_iconSize == 0 && _miniIconSize == 0);
        _iconSize = iconSize;
        _miniIconSize = miniIconSize;
        if (!wasUnset) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self iconSizesChanged];
                [self->_springboard reloadItemContents:NO];
            });
        }
    }
}

- (void)iconSizesChanged {
}

- (BOOL)handleEvent:(id)arg1 {
    if (_visible) {
        _lastEventShouldBeHandledByDock = 0;
        __autoreleasing id winArr[1] = { [self containerWindow] };
        __autoreleasing id layerArr[1] = { _layer };
        [[ECModalEventController sharedController] handleEvent:arg1 windows:winArr topLayers:layerArr windowCount:1];
        return (_lastEventShouldBeHandledByDock == 0);
    }
    return NO;
}

- (int)handleDragEvent:(void *)arg1 type:(long long)arg2 {
    __autoreleasing id winArr[1] = { [self containerWindow] };
    __autoreleasing id layerArr[1] = { _layer };
    int res = [[ECModalEventController sharedController] handleDrag:arg1
                                                               type:arg2
                                                            windows:winArr
                                                          topLayers:layerArr
                                                        windowCount:1];
    if (arg2 == 1000003 && res != 0) {
        CALayer *sbLayer = [_springboard layer];
        if ([sbLayer respondsToSelector:@selector(cancelTimers)]) {
            [(ECSBLayer *)sbLayer cancelTimers];
        }
    }
    return res;
}

- (void)displayChanged {
    if ([_springboard visible]) {
        [_springboard setVisible:NO];
    }
    [_springboard invalidate];
    [_springboard setZoomFactor:[self getZoomFactorFromPrefs]];
    [self layout];
}

- (void)scaleFactorChanged {
    float scale = LPDisplayScaleFactor([self display]);
    [_springboard setScaleFactor:scale];
    _iconSize = 0;
}

- (id)zoomFactorsPrefKey {
    return nil;
}

- (void)zoomFactorChanged:(double)arg1 {
    CGRect bounds = [self totalScreenBounds];
    NSString *resKey = [NSString stringWithFormat:@"%d %d", (int)bounds.size.width, (int)bounds.size.height];
    NSString *prefKey = [self zoomFactorsPrefKey];
    if (!prefKey) return;
    NSDictionary *existing = LPDockPrefObject(prefKey, [NSDictionary class]);
    NSMutableDictionary *updated = existing
        ? [[NSMutableDictionary alloc] initWithDictionary:existing]
        : [[NSMutableDictionary alloc] initWithCapacity:0];
    updated[resKey] = @(arg1);
    [[NSUserDefaults standardUserDefaults] setObject:updated forKey:prefKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)_handleInitialSourceScanCompletion {
    NSArray *rootChildren = [_rootPage children];
    NSArray *purgatoryItems = [_rootPage allPurgatoryItems];
    if ([rootChildren count] == 0) {
        [_appLayout layoutForInitial:purgatoryItems];
    } else {
        [_appLayout layoutItemsToNextAvailableSpace:purgatoryItems withOptions:0];
        NSDictionary *dbInfo = [[_appManager storage] dbInfo];
        NSUInteger excludeVer = (NSUInteger)[dbInfo[@"excludeListVersionLP"] integerValue];
        NSUInteger gameVer = (NSUInteger)[dbInfo[@"includeAsGameListVersionLP"] integerValue];
        NSUInteger curateVer = (NSUInteger)[dbInfo[@"curateListVersionLP"] integerValue];

        __block LPGroup *gamesGroup = nil;
        [_appLayout fixupLayoutWithExcludeListVersion:excludeVer
                             includeAsGameListVersion:gameVer
                                      curationVersion:curateVer
                                         itemExcluded:^(LPItem *item) {
                                             id parent = [item parentContainer];
                                             if ([item isKindOfClass:[LPRunnable class]]) {
                                                 [self->_appManager forgetRunnable:item];
                                             }
                                             [[parent children] removeObject:item];
                                         }
                                   itemIncludedAsGame:^(LPItem *item) {
                                       if (!gamesGroup) {
                                           gamesGroup = [self->_appLayout groupForKind:1];
                                           if (!gamesGroup) return;
                                       }
                                       LPPage *page = [gamesGroup firstAvailablePageWithMaxCount:[self->_appLayout maxPerGroupPage]
                                                                               createIfNecessary:YES];
                                       if (page && [item parentGroup] != gamesGroup) {
                                           id oldParent = [item parentContainer];
                                           [[page children] addObject:item];
                                           [[oldParent children] removeObject:item];
                                       }
                                   }
                                          changesMade:^(BOOL excludeChanged, BOOL gameChanged, BOOL curateChanged) {
                                              if (excludeChanged) {
                                                  [[self->_appManager storage] setDBInfoValue:@([self->_appLayout excludeListVersion])
                                                                                       forKey:@"excludeListVersionLP"];
                                              }
                                              if (gameChanged) {
                                                  [[self->_appManager storage] setDBInfoValue:@([self->_appLayout includeAsGameListVerison])
                                                                                       forKey:@"includeAsGameListVersionLP"];
                                              }
                                              if (curateChanged) {
                                                  [[self->_appManager storage] setDBInfoValue:@([self->_appLayout curationVerison])
                                                                                       forKey:@"curateListVersionLP"];
                                              }
                                          }];
    }

    [_rootPage purgePurgatory];
    [[_appManager storage] markInitialSetupComplete];

    Class runnableClass = [LPRunnable class];
    __weak Springboard *weakSelf = self;

    [_rootPage iterateChildren:^(LPItem *item) {
        Springboard *strongSelf = weakSelf;
        if (!strongSelf) return;
        if ([item isKindOfClass:runnableClass]) {
            [strongSelf _requestImagesForRunnable:item];
        }
        [strongSelf registerObservationOfItem:item];
    }];

    [_appLayout setPageAddedBlock:^(LPPage *page, NSUInteger idx) {
        Springboard *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf->_springboard insertItem:page atIndex:idx ofParentItem:[page parentGroup]];
    }];

    [_appLayout setItemAddedBlock:^(LPItem *item, NSUInteger idx) {
        Springboard *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf->_springboard insertItem:item atIndex:idx ofParentItem:[item parentPage]];
        [strongSelf registerObservationOfItem:item];
    }];

    [_appLayout setItemMoved:^(LPItem *item, NSUInteger idx) {
        Springboard *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf->_springboard removeItem:item animating:NO];
        void (^addedBlock)(id, NSUInteger) = [strongSelf->_appLayout itemAddedBlock];
        if (addedBlock) addedBlock(item, idx);
    }];

    [_appLayout setItemRemoved:^(LPItem *item) {
        Springboard *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf->_springboard removeItem:item animating:NO];
    }];

    [_appLayout setItemNotAddedBlock:^(LPItem *item) {
        Springboard *strongSelf = weakSelf;
        if (!strongSelf) return;
        id parent = [item parentContainer];
        [strongSelf unregisterObservationOfItem:item];
        if ([item isKindOfClass:[LPRunnable class]]) {
            [strongSelf->_appManager forgetRunnable:item];
        }
        [[parent children] removeObject:item];
    }];

    [self _removeLoadingLayer];
    [_springboard invalidate];
    _scanningComplete = 1;
    [self initialSetupComplete];
}

- (void)observeValueForKeyPath:(id)arg1 ofObject:(id)arg2 change:(id)arg3 context:(void *)arg4 {
    if (arg4 == &kSpringboardSourcesScanningContext) {
        if ([arg1 isEqualToString:@"sourcesStillScanning"]) {
            if (![_appManager sourcesStillScanning] && !_scanningComplete) {
                [self _handleInitialSourceScanCompletion];
                _scanningComplete = 1;
            }
        }
    } else if (arg4 == &kSpringboardItemObservationContext) {
        LPItem *item = arg2;
        if ([item parentContainer] != nil) {
            [self _refreshItem:item property:arg1];
            if ([arg1 isEqualToString:@"progress"]) {
                id parent = [item parentContainer];
                if ([parent isMemberOfClass:[LPGroup class]]) {
                    [self _refreshItem:parent property:@"progress"];
                }
            }
        }
    } else if (arg4 != &kSpringboardRootProgressContext) {
        [super observeValueForKeyPath:arg1 ofObject:arg2 change:arg3 context:arg4];
    }
}

- (void)checkAndUpdateIfDisplayChanged {
    unsigned int disp = [self display];
    if (_lastDisplay != 0) {
        if (disp == _lastDisplay) return;
        CGColorSpaceRef cs = CGDisplayCopyColorSpace(disp);
        if (cs) {
            [[self containerWindow] setColorSpace:cs];
            CFRelease(cs);
        }
        [_springboard invalidate];
    }
    _lastDisplay = disp;
}

- (void)regionOrHiddenAppEligibilityChanged:(id)arg1 {
    (void)arg1;
}

- (void)purgeItemContentsLater {
    if (_purgeItemsTimer) {
        dispatch_source_cancel(_purgeItemsTimer);
        _purgeItemsTimer = nil;
    }
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(timer, ^{
        if (self->_purgeItemsTimer) {
            dispatch_source_cancel(self->_purgeItemsTimer);
            self->_purgeItemsTimer = nil;
        }
        if (!self->_visible && self->_visibility == 0.0f) {
            [self->_springboard purgeItemContents:NO];
            [self->_rootPage setShouldCacheIcons:NO];
        }
    });
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 5LL * NSEC_PER_SEC), DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(timer);
    _purgeItemsTimer = timer;
}

- (void)_setVisible:(BOOL)arg1 reason:(id)arg2 {
    os_log(LPLogSpringboard(), "Launchpad SPI changing to %s for %@", arg1 ? "visible" : "NOT visible", arg2);
    if ((_visible != 0) != arg1) {
        if (!arg1) {
            _visible = 0;
            if (gExpose && [gExpose respondsToSelector:@selector(exitingLaunchpad)]) {
                [gExpose exitingLaunchpad];
            }
        } else {
            if (gExpose && [gExpose respondsToSelector:@selector(enteringLaunchpad)]) {
                [gExpose enteringLaunchpad];
            }
            _visible = 1;
        }
    }
}

- (void)setVisible:(BOOL)arg1 slow:(BOOL)arg2 reason:(id)arg3 {
    os_log(LPLogSpringboard(), "Launchpad changing to %s for %@", arg1 ? "visible" : "NOT visible", arg3);
    if ((_visible != 0) == arg1) return;

    if (_purgeItemsTimer) {
        dispatch_source_cancel(_purgeItemsTimer);
        _purgeItemsTimer = nil;
    }

    if (!arg1) {
        if ([_springboard dragging]) return;
        if (gNotificationCenter && [gNotificationCenter respondsToSelector:@selector(closeIfNecessaryImmediate)]) {
            [gNotificationCenter closeIfNecessaryImmediate];
        }
    } else {
        if (gSpaces && [gSpaces respondsToSelector:@selector(anySwitchingOccurring)] && [gSpaces anySwitchingOccurring]) return;
        if ([_springboard dragging]) return;
        if (gDragController && [gDragController respondsToSelector:@selector(currentDragContents)] &&
            ([gDragController currentDragContents] & 0x10) != 0) return;
        if (gNotificationCenter && [gNotificationCenter respondsToSelector:@selector(closeIfNecessaryImmediate)]) {
            [gNotificationCenter closeIfNecessaryImmediate];
        }
        if (gExpose && [gExpose respondsToSelector:@selector(mode)] && [gExpose mode] != 0) {
            if ([gExpose respondsToSelector:@selector(exit)]) [gExpose exit];
        }
    }

    [self _setVisible:arg1 reason:arg3];
    _axGenerationCount += 1;

    if (!_visible) {
        [self _enterExitAnimation:NO slow:arg2];
        [self purgeItemContentsLater];
        if (_forcedDockHidden) {
            if (gDockBar && [gDockBar respondsToSelector:@selector(visibilityController)]) {
                [[gDockBar visibilityController] removeForceDockHiddenWithReason:@"LaunchPad Show Group"];
            }
            _forcedDockHidden = 0;
        }
        _resumedDownloadingApp = 0;
        ECAlertPanel *panel = [ECAlertPanel activeAlertPanel];
        if (panel) {
            [panel dismiss];
        }
        if (gDragController && [gDragController respondsToSelector:@selector(setLaunchpadDragging:)]) {
            [gDragController setLaunchpadDragging:NO];
        }
        _axObserverStore = nil;
    } else {
        _deferLayout = NO;
        [_rootPage setShouldCacheIcons:YES];
        [self checkAndUpdateIfDisplayChanged];
        [_springboard setZoomFactor:[self getZoomFactorFromPrefs]];
        [_springboard reloadItemContents:NO];
        [self layout];
        [self _enterExitAnimation:YES slow:arg2];
        [self processPendingUpdates];
    }

    [_springboard setVisible:(_visible != 0)];
}

- (BOOL)handleRunnableOpen:(id)arg1 atURL:(id)arg2 fromFrame:(CGRect)arg3 toFrame:(CGRect *)arg4 {
    (void)arg1; (void)arg2; (void)arg3; (void)arg4;
    return NO;
}

- (void)performOpenAnimationForRunnable:(id)arg1 withImage:(id)arg2 atFrame:(CGRect)arg3 toFrame:(CGRect)arg4 {
    (void)arg1;
    double scaleX = 2.0;
    double scaleY = 2.0;
    if (CGRectGetWidth(arg4) != 0.0 && CGRectGetWidth(arg3) != 0.0) {
        scaleX = CGRectGetWidth(arg4) / CGRectGetWidth(arg3);
    }
    if (CGRectGetHeight(arg4) != 0.0 && CGRectGetHeight(arg3) != 0.0) {
        scaleY = CGRectGetHeight(arg4) / CGRectGetHeight(arg3);
    }
    CATransform3D targetTransform = CATransform3DMakeScale(scaleX, scaleY, 1.0);

    CALayer *animLayer = [[CALayer alloc] init];
    BOOL slow = NO;
    if (gDockGlobals && [gDockGlobals respondsToSelector:@selector(slowMotionAllowed)] && [gDockGlobals slowMotionAllowed]) {
        slow = [ECModalEventController shiftKeyDown];
    }
    double duration = slow ? 5.0 : 0.25;

    [animLayer setContents:arg2];
    BOOL disabled = ECDisableActionsBegin();
    [animLayer setFrame:arg3];
    [animLayer setOpacity:0.9f];
    [animLayer setTransform:CATransform3DIdentity];
    [[[self containerWindow] layer] addSublayer:animLayer];
    ECDisableActionsEnd(disabled);

    [CATransaction flush];
    [CATransaction setAnimationDuration:duration];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    ECSetAnimationDuration(duration);
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        BOOL dis = ECDisableActionsBegin();
        [animLayer removeFromSuperlayer];
        ECDisableActionsEnd(dis);
    }];
    [animLayer setTransform:targetTransform];
    if (!CGRectIsEmpty(arg4)) {
        [animLayer setPosition:CGPointMake(CGRectGetMidX(arg4), CGRectGetMidY(arg4))];
    }
    [animLayer setOpacity:0.1f];
    [CATransaction commit];
}

- (void)uninstallRunnable:(id)arg1 withResult:(id)arg2 {
    (void)arg1;
    if (arg2) {
        void (^cb)(BOOL) = (void (^)(BOOL))arg2;
        cb(NO);
    }
}

- (void)flyStoreIconBegin {
}

- (void)flyStoreIconComplete {
}

- (void)bounceDockIcon {
}

- (void)initialSetupComplete {
}

- (void)processPendingUpdates {
    if ([_staleProperties count] == 0) return;
    NSMapTable *table = _staleProperties;
    for (id item in table) {
        NSSet *props = [[_staleProperties objectForKey:item] copy];
        for (NSString *prop in props) {
            [self _refreshItem:item property:prop];
        }
    }
    [_staleProperties removeAllObjects];
}

- (void)updateDesktopImages {
    ECSBPager *pager = [[self ecspringboard] pager];
    if (!_desktopLayer) {
        [[self ecspringboard] refreshDesktopLayers];
        return;
    }
    if (![pager openingGroup] && ![pager closingGroup] && _visible) {
        CALayer *newDesktop = [self _newDesktopLayer];
        CALayer *oldDesktop = _desktopLayer;

        BOOL disabled = ECDisableActionsBegin();
        [newDesktop setOpacity:0.0f];
        [newDesktop setFrame:oldDesktop ? [oldDesktop frame] : CGRectZero];
        [_desktopContainerLayer addSublayer:newDesktop];
        ECDisableActionsEnd(disabled);

        [CATransaction flush];
        [CATransaction begin];
        [CATransaction setAnimationDuration:2.0];
        [CATransaction setCompletionBlock:^{
            BOOL dis = ECDisableActionsBegin();
            [oldDesktop removeFromSuperlayer];
            ECDisableActionsEnd(dis);
        }];
        [newDesktop setOpacity:1.0f];
        _desktopLayer = newDesktop;
        [_springboard refreshDesktopLayers];
        [CATransaction commit];

        if (gSpaces && [gSpaces respondsToSelector:@selector(currentSpaceForDisplay:)]) {
            id curSpace = [gSpaces currentSpaceForDisplay:[self display]];
            _desktopLastUUID = [curSpace uuid];
        }
        _desktopStale = 0;
    } else {
        _desktopStale = 1;
    }
}

- (BOOL)leftMouseDown:(id)arg1 {
    ECEvent *event = arg1;
    CGRect dockRect = CGRectZero;
    if (gDockBar && [gDockBar respondsToSelector:@selector(inBarRect)]) {
        dockRect = [gDockBar inBarRect];
    }
    BOOL inDock = CGRectContainsPoint(dockRect, [event location]);
    BOOL shown = [_springboard groupShown];
    if (!shown) {
        if (!inDock) {
            [self setVisible:NO reason:@"left mouse down outside Dock"];
        }
    } else {
        [_springboard setGroupShown:NO];
    }
    return shown;
}

- (BOOL)keyDown:(id)arg1 {
    ECEvent *event = arg1;
    BOOL handled = [_springboard keyDown:event];
    unsigned short keyData = [event keyData];
    if (!handled && (![self editing] || ![_springboard handleTextInputKeyEvent:event])) {
        if (keyData < 0xF700) {
            if (keyData == 0x03 || keyData == 0x0D) {
                if ([self editing]) {
                    [self setEditing:NO];
                }
            } else if (keyData == 0x1B) {
                [self performCancel];
            }
        } else if (_visible) {
            long long navDir = -1;
            switch (keyData) {
                case 0xF700: navDir = 0; break; // Up
                case 0xF701: navDir = 1; break; // Down
                case 0xF702: navDir = 2; break; // Left
                case 0xF703: navDir = 3; break; // Right
                case 0xF729: navDir = 6; break; // Home
                case 0xF72B: navDir = 7; break; // End
                case 0xF72C: navDir = 8; break; // PageUp
                case 0xF72D: navDir = 9; break; // PageDown
                default: break;
            }
            if (navDir >= 0) {
                [_springboard navigate:navDir withEvent:event];
            }
        }
    }

    unsigned long long flags = [event flags];
    BOOL cmdOptCtrl = ((flags >> 20) & 1) && ((flags >> 19) & 1) && ((flags >> 18) & 1);
    if (cmdOptCtrl) {
        if (keyData == 'D' || keyData == 'd') {
            CALayer *winLayer = [[self containerWindow] layer];
            NSString *path = [NSString stringWithFormat:@"/tmp/SpringboardLayerDump%f.caar", CFAbsoluteTimeGetCurrent()];
            LPEncodeLayerTreeToFile(winLayer, path.UTF8String);
        } else if (keyData == 'E' || keyData == 'e') {
            [_springboard setEditing:![_springboard editing]];
        } else if (keyData == 'V' || keyData == 'v') {
            [_springboard validateData];
        } else if (keyData == 'C' || keyData == 'c' || keyData == 'X' || keyData == 'x') {
            gShowDeleteBadges = !gShowDeleteBadges;
        }
    }
    return YES;
}

- (BOOL)keyUp:(id)arg1 {
    if (![_springboard keyUp:arg1]) {
        if ([self editing] && [_springboard handleTextInputKeyEvent:arg1]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)flagsChanged:(id)arg1 {
    if ([self editing] && [_springboard handleTextInputKeyEvent:arg1]) {
        return YES;
    }
    return [_springboard flagsChanged:arg1];
}

static CFTimeInterval sDeletionAuthCooldownUntil = 0.0;

- (void)extendDeletionAuthCooldown:(double)seconds {
    CFTimeInterval target = CACurrentMediaTime() + seconds;
    if (target > sDeletionAuthCooldownUntil) {
        sDeletionAuthCooldownUntil = target;
    }
}

- (BOOL)hasActiveDeletionAction {
    return ([_appsWithDeletionAction count] > 0 ||
            [ECAlertPanel activeAlertPanel] != nil ||
            CACurrentMediaTime() < sDeletionAuthCooldownUntil);
}

- (void)lostKeyFocus:(id)arg1 {
    if ([ECAlertPanel activeAlertPanel] != nil) return;
    if ([_appsWithDeletionAction count] > 0) return;
    if ([arg1 notifyCode] == 0x4000) return;
    ECTextInputLayer *inputLayer = [_springboard activeTextInputLayer];
    if (!inputLayer || (![inputLayer hasFocus] && ![inputLayer textFieldActive])) {
        [self setVisible:NO reason:@"lost key focus"];
    }
}

- (id)valueForKey:(id)arg1 ofItem:(id)arg2 withInfo:(id)arg3 {
    (void)arg3;
    NSString *key = arg1;
    id item = arg2;

    if (!item) {
        if ([key isEqualToString:@"items"]) {
            if (_searching) return _searchPages;
            return [_rootPage children];
        }
        return nil;
    }

    if ([key isEqualToString:@"items"]) {
        if (_searching) {
            if ([item isKindOfClass:[SBSearchPage class]]) {
                return [(SBSearchPage *)item items];
            }
            return nil;
        }
        if (LPObjectConformsToItemContainer(item) && ![item isKindOfClass:[LPDownloadingApp class]]) {
            return [item children];
        }
        return nil;
    }

    if ([key isEqualToString:@"kind"]) {
        if ([item isKindOfClass:[LPPage class]]) return @"page";
        if ([item isKindOfClass:[LPGroup class]]) return @"group";
        return @"item";
    }

    if ([key isEqualToString:@"icon"]) {
        if (!_visible) return nil;
        [self _ensureIconSizes];
        if ([item isKindOfClass:[LPRunnable class]] || [item isKindOfClass:[LPDownloadingApp class]]) {
            [item retrieveImageOfLargeSize:_iconSize andMiniSize:_miniIconSize];
        }
        id img = [item icon];
        if (img) return img;
        float scale = LPDisplayScaleFactor([self display]);
        ECSizedIconImageCacheEntry *entry = [ECSizedIconImageCache entryWithIcon:nil
                                                                         forSize:(int)_iconSize
                                                                  andScaleFactor:scale];
        return [entry image];
    }

    if ([key isEqualToString:@"miniIcon"]) {
        if (!_visible) return nil;
        [self _ensureIconSizes];
        if ([item isKindOfClass:[LPRunnable class]] || [item isKindOfClass:[LPDownloadingApp class]]) {
            [item retrieveImageOfLargeSize:_iconSize andMiniSize:_miniIconSize];
        }
        id img = [item miniIcon];
        if (img) return img;
        float scale = LPDisplayScaleFactor([self display]);
        ECSizedIconImageCacheEntry *entry = [ECSizedIconImageCache entryWithIcon:nil
                                                                         forSize:(int)_miniIconSize
                                                                  andScaleFactor:scale];
        return [entry image];
    }

    if ([key isEqualToString:@"progress"]) {
        NSString *fmt = [[NSBundle mainBundle] localizedStringForKey:@"%@ of %@" value:@"" table:nil];
        float progVal = -1.0f;
        NSString *progStr = @"";
        if (LPObjectConformsToItemProgress(item)) {
            id<LPItemProgressBridge> progItem = (id<LPItemProgressBridge>)item;
            progVal = [progItem progress];
            double totalBytes = [progItem progressTotalBytes];
            double dlBytes = [progItem progressDownloadedBytes];
            if (totalBytes > 0.0) {
                progStr = LPFormatByteProgress(totalBytes, dlBytes, fmt);
            }
        }
        return @{
            @"progressValue": @(progVal),
            @"progressString": progStr ?: @""
        };
    }

    if ([key isEqualToString:@"notFound"]) {
        if (![item isKindOfClass:[LPRunnable class]]) return nil;
        return [item valueForKey:key];
    }

    if ([key isEqualToString:@"deletable"]) {
        if ([item isKindOfClass:[LPRunnable class]]) {
            return [item valueForKey:key];
        }
        if ([item isKindOfClass:[LPDownloadingApp class]]) {
            return @YES;
        }
        return nil;
    }

    if ([key isEqualToString:@"recentlyAdded"]) {
        if ([item isKindOfClass:[LPRunnable class]]) {
            return [item valueForKey:key];
        }
        if ([item isKindOfClass:[LPDownloadingApp class]]) {
            return @NO;
        }
        return nil;
    }

    if ([key isEqualToString:@"title"]) {
        if ([item isKindOfClass:[LPDownloadingApp class]]) {
            NSString *status = [(LPDownloadingApp *)item statusString];
            return status ?: [item title];
        }
        return [item title];
    }

    if ([key isEqualToString:@"actualTitle"]) {
        return [item title];
    }

    if ([key isEqualToString:@"status"]) {
        return [item statusLabel];
    }

    if ([key isEqualToString:@"isRestricted"]) {
        if (![item isKindOfClass:[LPRunnable class]]) return nil;
        return @([(LPRunnable *)item isRestricted]);
    }

    if ([key isEqualToString:@"isBeta"]) {
        if (![item isKindOfClass:[LPRunnable class]] && ![item isKindOfClass:[LPDownloadingApp class]]) return nil;
        return @([item isBeta]);
    }

    return [item valueForKey:key];
}

- (void)setValue:(id)arg1 forKey:(id)arg2 ofItem:(id)arg3 {
    [arg3 setValue:arg1 forKey:arg2];
}

- (void)moveItem:(id)arg1 toIndex:(unsigned long long)arg2 onPage:(id)arg3 {
    NSAssert(arg3 != nil, @"moveItem cannot be called with nil page");
    NSAssert(arg1 != nil, @"moveItem item cannot be nil");
    LPPage *page = arg3;
    [[page children] insertObject:arg1 atIndex:(NSUInteger)arg2];
    [page setUserManipulated:YES];
}

- (void)removeItem:(id)arg1 onPage:(id)arg2 {
    (void)arg2;
    if ([arg1 isKindOfClass:[LPGroup class]]) {
        LPGroup *group = arg1;
        NSAssert([[group children] count] == 0,
                 @"Removing a group with children isn't allowed. Something bad happened: %@ %@", group, arg2);
    }
    [self _addItemToRemove:arg1];
}

- (void)removePage:(id)arg1 {
    [[_rootPage children] removeObject:arg1];
}

- (id)addPage {
    LPPage *page = [[LPPage alloc] initWithItems:nil];
    [[_rootPage children] addObject:page];
    return page;
}

- (id)addPageToGroup:(id)arg1 {
    if (![arg1 isKindOfClass:[LPGroup class]]) return nil;
    LPPage *page = [[LPPage alloc] initWithItems:nil];
    [[(LPGroup *)arg1 children] addObject:page];
    return page;
}

- (void)removePage:(id)arg1 fromGroup:(id)arg2 {
    NSAssert(arg1 != nil, @"removePage:fromGroup: cannot be called with nil page");
    NSAssert(arg2 != nil, @"removePage:fromGroup: cannot be called with nil group");
    if ([arg2 isKindOfClass:[LPGroup class]]) {
        [[(LPGroup *)arg2 children] removeObject:arg1];
    }
}

- (void)moveItem:(id)arg1 toIndex:(unsigned long long)arg2 ofGroup:(id)arg3 onPage:(id)arg4 {
    (void)arg4;
    NSAssert(arg3 != nil, @"moveItem cannot be called with nil group");
    NSAssert(arg1 != nil, @"moveItem cannot be called with nil item");
    LPGroup *group = arg3;
    NSAssert([[group children] count] > 0, @"moveItem cannot be called when there are no pages in the group");
    LPPage *firstPage = [group children][0];
    [[firstPage children] insertObject:arg1 atIndex:(NSUInteger)arg2];
    [group setUserManipulated:YES];
    [firstPage setUserManipulated:YES];
}

- (id)rootLayerForGroups {
    return _layer;
}

- (id)makeGroupUsingItem:(id)arg1 withItem:(id)arg2 atIndex:(unsigned long long)arg3 onPage:(id)arg4 {
    NSAssert(arg4 != nil, @"makeGroupUsingItem cannot be called with nil page");
    NSAssert(arg2 != nil, @"makeGroupUsingItem cannot be called with nil item");
    NSAssert(arg1 != nil, @"makeGroupUsingItem cannot be called with nil targetItem");

    NSString *untitled = [[NSBundle mainBundle] localizedStringForKey:@"Untitled" value:@"" table:nil];
    LPPage *page = arg4;
    LPGroup *group = [[LPGroup alloc] initGroupWithTitle:untitled andChildren:nil];
    LPPage *groupPage = [[LPPage alloc] initWithItems:nil];

    if (arg3 == NSNotFound) {
        [[page children] addObject:group];
        fprintf(stderr, "Appending new group, as index of targetItem was not determinable. Maybe we should assert?");
    } else {
        [[page children] insertObject:group atIndex:(NSUInteger)arg3];
    }

    [[group children] addObject:groupPage];
    NSArray *itemsToAdd = arg2 ? @[arg1, arg2] : @[arg1];
    [[groupPage children] addObjectsFromArray:itemsToAdd];
    [self registerObservationOfItem:group];
    return group;
}

- (id)pagesOfGroup:(id)arg1 {
    NSAssert(arg1 != nil, @"pagesOfGroup cannot be called with nil group");
    return [arg1 children];
}

- (void)performChanges:(id)arg1 {
    void (^changesBlock)(void) = (void (^)(void))arg1;
    if (_rebuildingModel) {
        os_log(LPLogSpringboard(), "*** Ingore performChanges, still resetting state ***");
        return;
    }
    os_log(LPLogSpringboard(), "*********Starting change transaction.*********");
    LPStorage *storage = [_appManager storage];
    LPStorageTransaction *txn = [storage beginTransaction];
    if (changesBlock) changesBlock();
    sTransactionCount += 1;
    [storage commitTransaction:txn];
    if (gValidateSpringboardData) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self->_springboard validateData];
        });
    }
    os_log(LPLogSpringboard(), "*******Done change transaction.*********");
}

- (BOOL)canMakeGroupUsingItem:(id)arg1 withItem:(id)arg2 {
    (void)arg1; (void)arg2;
    return YES;
}

- (id)nameForGroupUsingItem:(id)arg1 withItem:(id)arg2 {
    (void)arg2;
    if ([arg1 isKindOfClass:[LPRunnable class]] || [arg1 isKindOfClass:[LPDownloadingApp class]]) {
        NSString *cat = [arg1 category];
        if (cat) return cat;
    }
    return [[NSBundle mainBundle] localizedStringForKey:@"Untitled" value:@"" table:nil];
}

- (void)_axPostNotification:(id)arg1 forClientGroupItem:(id)arg2 {
    (void)arg1;
    ECSBItem *item = [_springboard itemForClientItem:arg2];
    if (!item) return;
    ECSBItemLayer *itemLayer = [item itemLayer];
    if (!itemLayer || ![itemLayer isGroupItem]) return;
    (void)[(ECSBGroupItemLayer *)itemLayer group];
}

- (void)groupShownForItem:(id)arg1 atIndex:(unsigned long long)arg2 {
    (void)arg2;
    if ([self showsDock]) {
        if (gDockBar && [gDockBar respondsToSelector:@selector(visibilityController)]) {
            [[gDockBar visibilityController] forceDockHiddenWithReason:@"LaunchPad Show Group"];
        }
        _forcedDockHidden = 1;
    }
    [self _axPostNotification:@"AXCreated" forClientGroupItem:arg1];
}

- (void)groupHiddenForItem:(id)arg1 atIndex:(unsigned long long)arg2 {
    (void)arg2;
    if (_forcedDockHidden) {
        if (gDockBar && [gDockBar respondsToSelector:@selector(visibilityController)]) {
            [[gDockBar visibilityController] removeForceDockHiddenWithReason:@"LaunchPad Show Group"];
        }
        _forcedDockHidden = 0;
    }
    [self _axPostNotification:@"AXUIElementDestroyed" forClientGroupItem:arg1];
}

- (id)rootLayerForDragging {
    return [[self containerWindow] layer];
}

- (void)didBeginDragOfItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3 {
    (void)arg1; (void)arg2; (void)arg3;
    _dragRef = NULL;
    _dragInDock = 0;
    _dragEnteredDock = 0;
    WALayerKitWindow *win = [self containerWindow];
    if ([win respondsToSelector:@selector(resetExternalDockDragState)]) {
        [win resetExternalDockDragState];
    }
    if (gDragController && [gDragController respondsToSelector:@selector(setLaunchpadDragging:)]) {
        [gDragController setLaunchpadDragging:YES];
    }
}

- (BOOL)didDragItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3 {
    ECEvent *event = arg2;
    CALayer *itemLayer = arg3;
    CGRect dockRect = CGRectZero;
    if (gDockBar && [gDockBar respondsToSelector:@selector(inBarRect)]) {
        dockRect = [gDockBar inBarRect];
    }
    BOOL inDock = CGRectContainsPoint(dockRect, [event location]);
    if (!inDock) {
        if (_dragEnteredDock) {
            [itemLayer setOpacity:(float)_savedItemLayerOpacity];
            _dragEnteredDock = 0;
        }
    } else {
        if (!_dragEnteredDock) {
            float op = [itemLayer opacity];
            _savedItemLayerOpacity = (double)op;
            [itemLayer setOpacity:op * 0.5f];
            _dragEnteredDock = 1;
        }
        if (_dragRef == NULL && [arg1 isKindOfClass:[LPRunnable class]]) {
            LPRunnable *runnable = (LPRunnable *)arg1;
            NSURL *url = [runnable fileURLForDrag] ?: [runnable lastURL];
            WALayerKitWindow *win = [self containerWindow];
            if (url && url.isFileURL &&
                [win respondsToSelector:@selector(beginExternalDockDragForURL:deletable:)] &&
                [win beginExternalDockDragForURL:url deletable:[runnable deletable]]) {
                _dragRef = (void *)1;
            }
        }
    }
    if (_dragRef != NULL) {
        _dragInDock = inDock ? 1 : 0;
    }
    return (_dragInDock != 0);
}

- (BOOL)willEndDragOfItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3 {
    (void)arg1;
    if (_dragEnteredDock) {
        [(CALayer *)arg3 setOpacity:(float)_savedItemLayerOpacity];
        _dragEnteredDock = 0;
    }
    if (_dragRef == NULL) return NO;
    WALayerKitWindow *win = [self containerWindow];
    if ([win respondsToSelector:@selector(lastExternalDockDragOperation)] &&
        [win lastExternalDockDragOperation] != NSDragOperationNone) {
        return YES;
    }
    CGRect dockRect = CGRectZero;
    if (gDockBar && [gDockBar respondsToSelector:@selector(inBarRect)]) {
        dockRect = [gDockBar inBarRect];
    }
    return CGRectContainsPoint(dockRect, [(ECEvent *)arg2 location]);
}

- (void)didEndDragOfItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3 {
    (void)arg3;
    if (_dragRef != NULL) {
        WALayerKitWindow *win = [self containerWindow];
        NSDragOperation dragOp = [win respondsToSelector:@selector(lastExternalDockDragOperation)]
            ? [win lastExternalDockDragOperation]
            : NSDragOperationNone;
        if (dragOp == NSDragOperationDelete &&
            [arg1 isKindOfClass:[LPRunnable class]] &&
            [(LPRunnable *)arg1 deletable]) {
            [_springboard confirmRemoveItem:arg1];
        } else {
            CGRect dockRect = CGRectZero;
            if (gDockBar && [gDockBar respondsToSelector:@selector(inBarRect)]) {
                dockRect = [gDockBar inBarRect];
            }
            CGPoint loc = [(ECEvent *)arg2 location];
            if (CGRectContainsPoint(dockRect, loc) && [arg1 isKindOfClass:[LPRunnable class]]) {
                if (gDockBar && [gDockBar respondsToSelector:@selector(currentOverTileIsTrash)] &&
                    [gDockBar currentOverTileIsTrash] && [(LPRunnable *)arg1 deletable]) {
                    [_springboard confirmRemoveItem:arg1];
                }
            }
        }
        _dragRef = NULL;
        _dragInDock = 0;
        _dragEnteredDock = 0;
        if ([win respondsToSelector:@selector(resetExternalDockDragState)]) {
            [win resetExternalDockDragState];
        }
        if (gDragController && [gDragController respondsToSelector:@selector(endDragForcingTrashRedraw:)]) {
            [gDragController endDragForcingTrashRedraw:NO];
        }
    }
}

- (void)dragOfItemCompleted {
    [self _addUnplacedItems];
    [self _removeAllRemovedItems];
    [self _processCompleteStoreItems];
    if (gDragController && [gDragController respondsToSelector:@selector(setLaunchpadDragging:)]) {
        [gDragController setLaunchpadDragging:NO];
    }
}

- (void)cancelDragOfItem:(id)arg1 andLayer:(id)arg2 {
    (void)arg1;
    if (_dragEnteredDock) {
        [(CALayer *)arg2 setOpacity:(float)_savedItemLayerOpacity];
        _dragEnteredDock = 0;
    }
    if (_dragRef != NULL) {
        _dragRef = NULL;
        _dragInDock = 0;
        WALayerKitWindow *win = [self containerWindow];
        if ([win respondsToSelector:@selector(resetExternalDockDragState)]) {
            [win resetExternalDockDragState];
        }
        if (gDragController && [gDragController respondsToSelector:@selector(endDragForcingTrashRedraw:)]) {
            [gDragController endDragForcingTrashRedraw:NO];
        }
    }
    if (gDragController && [gDragController respondsToSelector:@selector(setLaunchpadDragging:)]) {
        [gDragController setLaunchpadDragging:NO];
    }
}

- (id)rootLayerForAlertPanel {
    return _layer;
}

- (BOOL)shouldPresentAlertPanelForAction:(id)arg1 ofItem:(id)arg2 withEvent:(id)arg3 {
    (void)arg1; (void)arg3;
    if ([arg2 isKindOfClass:[LPRunnable class]] && [(LPRunnable *)arg2 notFound]) {
        return NO;
    }
    return YES;
}

- (id)alertPanelMessageForAction:(id)arg1 ofItem:(id)arg2 {
    (void)arg1;
    NSString *fmt = [[NSBundle mainBundle] localizedStringForKey:@"Are you sure you want to delete the application “%@”?"
                                                           value:@""
                                                           table:nil];
    return [NSString stringWithFormat:fmt, [arg2 title]];
}

- (id)alertPanelInfoForAction:(id)arg1 ofItem:(id)arg2 {
    if (![arg1 isEqualToString:@"remove"] || ![arg2 isKindOfClass:[LPItem class]]) {
        return nil;
    }
    LPItem *item = arg2;
    NSString *titleKeyStr = @"Delete “%@”";
    NSString *actionKeyStr = @"Delete";
    if ([item isKindOfClass:[LPRunnable class]]) {
        LPRunnable *r = (LPRunnable *)item;
        if ([r isWebApp] || [r isShortcutDroplet]) {
            titleKeyStr = @"Remove “%@”";
            actionKeyStr = @"Remove";
        }
    }
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *titleFmt = [bundle localizedStringForKey:titleKeyStr value:@"" table:nil];
    NSString *title = [NSString stringWithFormat:titleFmt, [item title]];
    NSString *action = [bundle localizedStringForKey:actionKeyStr value:@"" table:nil];
    NSString *message = [self alertPanelMessageForAction:action ofItem:item];
    NSString *cancel = [bundle localizedStringForKey:@"Cancel" value:@"" table:nil];
    id icon = [item icon];
    if (icon) {
        return @{
            @"titleKey": title,
            @"messageKey": message,
            @"cancelKey": cancel,
            @"actionKey": action,
            @"iconKey": icon
        };
    }
    return @{
        @"titleKey": title,
        @"messageKey": message,
        @"cancelKey": cancel,
        @"actionKey": action
    };
}

- (void)willChangeToPage:(id)arg1 {
    (void)arg1;
}

- (void)didChangeToPage:(id)arg1 {
    (void)arg1;
}

- (BOOL)isStoreAppForThisLaunchpad:(id)arg1 {
    (void)arg1;
    return NO;
}

- (void)performActionForItem:(id)arg1 withEvent:(id)arg2 sender:(id)arg3 {
    (void)arg3;
    if ([arg1 isKindOfClass:[LPRunnable class]]) {
        CGRect rect = _springboard ? [_springboard globalBoundsOfIconForItem:arg1] : CGRectZero;
        [self _launchRunnable:arg1 withImageRect:rect withEvent:arg2];
    } else if ([arg1 isKindOfClass:[LPDownloadingApp class]]) {
        LPDownloadingApp *dl = arg1;
        long long st = [dl state];
        if (st == 5) {
            [_appManager resumeDownloadingApp:dl];
            _resumedDownloadingApp = 1;
        } else if (st == 2 || st == 8) {
            [_appManager pauseDownloadingApp:dl];
        }
    }
}

- (void)performRemoveActionForItem:(id)arg1 withEvent:(id)arg2 sender:(id)arg3 {
    (void)arg2; (void)arg3;
    if ([_appsWithDeletionAction containsObject:arg1]) return;
    if (!_appsWithDeletionAction) {
        _appsWithDeletionAction = [[NSMutableSet alloc] initWithCapacity:0];
    }
    [_appsWithDeletionAction addObject:arg1];
    if ([arg1 isKindOfClass:[LPDownloadingApp class]]) {
        LPDownloadingApp *dl = arg1;
        if ([dl state] != 6) {
            [_appManager cancelDownloadingApp:dl];
        }
    } else {
        [self _uninstallRunnable:arg1];
    }
}

- (void)cancelActionWithEvent:(id)arg1 sender:(id)arg2 {
    (void)arg1; (void)arg2;
    if (gDragController && [gDragController respondsToSelector:@selector(coreDragIsDragging)] &&
        [gDragController coreDragIsDragging]) {
        return;
    }
    if ([self deleting]) {
        [self setDeleting:NO];
        return;
    }
    if ([self visible]) {
        [self setVisible:NO reason:@"cancel action while visible"];
    }
}

- (double)getZoomFactorFromPrefs {
    CGRect bounds = [self totalScreenBounds];
    long long barOrientation = (gDockBar && [gDockBar respondsToSelector:@selector(barOrientation)])
        ? [gDockBar barOrientation] : 0;
    double factor;
    if (bounds.size.width > 1920.0) {
        factor = 0.6;
    } else if (bounds.size.width > 1680.0) {
        factor = 0.3;
    } else if (bounds.size.width > 1440.0) {
        factor = 0.2;
    } else {
        factor = 0.0;
    }
    if (barOrientation != 0 && factor > 0.1) {
        factor -= 0.1;
    }
    return factor;
}

- (void)_ensureIconSizes {
    if (_iconSize != 0) return;
    if (!_ensuringSize) {
        _ensuringSize = 1;
        [self layout];
        _ensuringSize = 0;
    }
}

- (void)_requestImagesForRunnable:(id)arg1 {
    [self _ensureIconSizes];
    [arg1 retrieveImageOfLargeSize:_iconSize andMiniSize:_miniIconSize];
}

- (BOOL)registerObservationOfItem:(id)arg1 {
    if (!_observedItems) {
        _observedItems = [[NSMutableSet alloc] initWithCapacity:0];
    }
    if ([_observedItems containsObject:arg1]) {
        return NO;
    }
    [arg1 addObserver:self forKeyPath:@"title" options:0 context:&kSpringboardItemObservationContext];
    [arg1 addObserver:self forKeyPath:@"icon" options:0 context:&kSpringboardItemObservationContext];
    [arg1 addObserver:self forKeyPath:@"miniIcon" options:0 context:&kSpringboardItemObservationContext];
    if (LPObjectConformsToItemProgress(arg1)) {
        [arg1 addObserver:self forKeyPath:@"progress" options:0 context:&kSpringboardItemObservationContext];
    }
    if ([arg1 isKindOfClass:[LPDownloadingApp class]]) {
        [arg1 addObserver:self forKeyPath:@"statusString" options:0 context:&kSpringboardItemObservationContext];
        [arg1 addObserver:self forKeyPath:@"isBeta" options:0 context:&kSpringboardItemObservationContext];
    }
    if ([arg1 isKindOfClass:[LPRunnable class]]) {
        [arg1 addObserver:self forKeyPath:@"notFound" options:0 context:&kSpringboardItemObservationContext];
        [arg1 addObserver:self forKeyPath:@"recentlyAdded" options:0 context:&kSpringboardItemObservationContext];
        [arg1 addObserver:self forKeyPath:@"isRestricted" options:0 context:&kSpringboardItemObservationContext];
        [arg1 addObserver:self forKeyPath:@"isBeta" options:0 context:&kSpringboardItemObservationContext];
    }
    [arg1 addObserver:self forKeyPath:@"statusLabel" options:0 context:&kSpringboardItemObservationContext];
    [_observedItems addObject:arg1];
    return YES;
}

- (BOOL)unregisterObservationOfItem:(id)arg1 {
    if (![_observedItems containsObject:arg1]) {
        return NO;
    }
    [arg1 removeObserver:self forKeyPath:@"title"];
    [arg1 removeObserver:self forKeyPath:@"icon"];
    [arg1 removeObserver:self forKeyPath:@"miniIcon"];
    if (LPObjectConformsToItemProgress(arg1)) {
        [arg1 removeObserver:self forKeyPath:@"progress"];
    }
    if ([arg1 isKindOfClass:[LPDownloadingApp class]]) {
        [arg1 removeObserver:self forKeyPath:@"statusString"];
        [arg1 removeObserver:self forKeyPath:@"isBeta"];
    }
    if ([arg1 isKindOfClass:[LPRunnable class]]) {
        [arg1 removeObserver:self forKeyPath:@"notFound"];
        [arg1 removeObserver:self forKeyPath:@"recentlyAdded"];
        [arg1 removeObserver:self forKeyPath:@"isRestricted"];
        [arg1 removeObserver:self forKeyPath:@"isBeta"];
    }
    [arg1 removeObserver:self forKeyPath:@"statusLabel"];
    [_observedItems removeObject:arg1];
    return YES;
}

- (void)_addItemsToNextAvailableSpace:(id)arg1 firstPage:(id *)arg2 {
    [_appLayout layoutItemsToNextAvailableSpace:arg1 withOptions:0];
    if (arg2 != NULL && [arg1 count] > 0) {
        *arg2 = [arg1[0] parentContainer];
    }
}

- (void)_addUnplacedItems {
    NSArray *items = [_rootPage allPurgatoryItems];
    if ([items count] > 0) {
        [self _addItemsToNextAvailableSpace:items firstPage:NULL];
        [_rootPage purgePurgatory];
    }
}

- (void)_postChangedNotification {
}

- (void)_runnableAdded:(id)arg1 {
    LPItem *runnable = [arg1 userInfo][@"kLPAppManagerRunnableKey"];
    if (!_scanningComplete) return;
    if ([runnable root] != _rootPage) return;

    [self _requestImagesForRunnable:runnable];
    [self registerObservationOfItem:runnable];
    [self _postChangedNotification];

    if (_addTimer) {
        dispatch_source_cancel(_addTimer);
        _addTimer = nil;
    }
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(timer, ^{
        if (self->_addTimer) {
            dispatch_source_cancel(self->_addTimer);
            self->_addTimer = nil;
        }
        if (gDragController && [gDragController respondsToSelector:@selector(launchpadDragging)] &&
            [gDragController launchpadDragging]) {
            return;
        }
        [self _addUnplacedItems];
    });
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(timer);
    _addTimer = timer;
}

- (void)_runnableRemoved:(id)arg1 {
    LPItem *runnable = [arg1 userInfo][@"kLPAppManagerRunnableKey"];
    if ([runnable root] == _rootPage && [runnable parentPage] != nil) {
        [self _addItemToRemove:runnable];
    }
}

- (void)_addItemToRemove:(id)arg1 {
    if (!_itemsToRemove) {
        _itemsToRemove = [[NSMutableSet alloc] initWithCapacity:0];
    }
    if ([arg1 isKindOfClass:[LPApp class]]) {
        NSString *bundleID = [(LPApp *)arg1 bundleIdentifier];
        if (gNotificationCenterBadges && [gNotificationCenterBadges respondsToSelector:@selector(tellNCAboutDeletedApp:)]) {
            [gNotificationCenterBadges tellNCAboutDeletedApp:bundleID];
        }
        [self _postChangedNotification];
    }
    [_itemsToRemove addObject:arg1];
    BOOL dragging = (gDragController && [gDragController respondsToSelector:@selector(launchpadDragging)])
        ? [gDragController launchpadDragging] : NO;
    if (!dragging) {
        [self _removeAllRemovedItems];
    }
}

- (void)_removeAllRemovedItems {
    Class groupClass = [LPGroup class];
    Class runnableClass = [LPRunnable class];
    id purgatory = [_rootPage purgatory];

    for (LPItem *item in _itemsToRemove) {
        id parent = [item parentContainer];
        if ([item isKindOfClass:groupClass] && [[(LPGroup *)item children] count] != 0) {
            os_log_error(LPLogSpringboard(), "Trying to remove an group with children. We shouldn't have gotten here.");
            continue;
        }
        [self unregisterObservationOfItem:item];
        BOOL hasDeleteAction = [_appsWithDeletionAction containsObject:item];
        if (hasDeleteAction) {
            [_rootPage addItemToPurgatory:item];
        } else {
            if ([item isKindOfClass:runnableClass]) {
                [_appManager forgetRunnable:item];
            }
            [[parent children] removeObject:item];
        }
        [_springboard removeItem:item animating:hasDeleteAction];

        if (parent != purgatory && [parent parentPage] != nil) {
            LPGroup *parentGroup = [parent parentGroup];
            if ([parentGroup isEmpty]) {
                [[parentGroup children] removeObjectIdenticalTo:parent];
                [_springboard removeItem:parent animating:NO];
                id grandParent = [parentGroup parentContainer];
                [[grandParent children] removeObjectIdenticalTo:parentGroup];
                [_springboard removeItem:parentGroup animating:NO];
            } else if ([parent isEmpty]) {
                [[parentGroup children] removeObjectIdenticalTo:parent];
                [_springboard removeItem:parent animating:NO];
            }
        }
    }
    [_itemsToRemove removeAllObjects];
}

- (void)_doAnimationToLaunchPadIcon:(id)arg1 {
    (void)arg1;
}

- (void)_doFlyAnimationIntoSpringboard:(id)arg1 {
    LPDownloadingApp *dl = arg1;
    CGRect fromRect = dl ? [dl flyFromRect] : CGRectZero;
    [_springboard setValue:@0 forKey:@"opacity" ofItem:dl];

    CALayer *animLayer = [[CALayer alloc] init];
    BOOL slow = (gDockGlobals && [gDockGlobals respondsToSelector:@selector(slowMotionAllowed)] &&
                 [gDockGlobals slowMotionAllowed] && [ECModalEventController shiftKeyDown]);
    double timeScale = slow ? 5.0 : (double)LPDockPrefFloat(@"firenze-animation-time", 0.5f);
    double baseDur = slow ? 5.0 : 1.0;

    CGRect toRect = _springboard ? [_springboard globalBoundsOfIconForItem:dl] : CGRectZero;
    CGRect mainBounds = CGDisplayBounds(CGMainDisplayID());
    double dist = hypot(CGRectGetMinX(toRect) - CGRectGetMinX(fromRect),
                        CGRectGetMinY(toRect) - CGRectGetMinY(fromRect));
    double diag = hypot(CGRectGetWidth(mainBounds), CGRectGetHeight(mainBounds));
    double duration = (diag > 0.0 ? (dist / diag) * timeScale : 0.0) + baseDur;

    double sx = (CGRectGetWidth(fromRect) > 0.0) ? (CGRectGetWidth(toRect) / CGRectGetWidth(fromRect)) : 1.0;
    double sy = (CGRectGetHeight(fromRect) > 0.0) ? (CGRectGetHeight(toRect) / CGRectGetHeight(fromRect)) : 1.0;

    [self flyStoreIconBegin];
    _appAnimatingIn = 1;

    BOOL disabled = ECDisableActionsBegin();
    [animLayer setContents:[dl flyFromImage]];
    [animLayer setFrame:fromRect];

    Class caFilterClass = NSClassFromString(@"CAFilter");
    if (caFilterClass) {
        id mono = [caFilterClass filterWithType:@"colorMonochrome"];
        if (mono) {
            [mono setValue:@0 forKey:@"inputAmount"];
            CGColorRef white = CGColorCreateGenericRGB(1.0, 1.0, 1.0, 0.5);
            [mono setValue:(__bridge id)white forKey:@"inputColor"];
            CGColorRelease(white);
            [animLayer setFilters:@[mono]];
        }
    }
    [[[self flyWindow] layer] addSublayer:animLayer];
    ECDisableActionsEnd(disabled);

    [CATransaction flush];
    [CATransaction setAnimationDuration:duration];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        [CATransaction begin];
        [CATransaction setAnimationDuration:1.0];
        [CATransaction setCompletionBlock:^{
            BOOL dis = ECDisableActionsBegin();
            [animLayer removeFromSuperlayer];
            ECDisableActionsEnd(dis);
            [self flyStoreIconComplete];
        }];
        [animLayer setOpacity:0.0f];
        self->_appAnimatingIn = 0;
        if ([dl parentContainer] == nil) {
            NSLog(@"Nothing to change the opacity of!");
        } else {
            [self->_springboard setValue:@1 forKey:@"opacity" ofItem:dl];
        }
        [self _processCompleteStoreItems];
        [CATransaction commit];
    }];

    CAKeyframeAnimation *scaleAnim = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    double midX = (sx > 1.0) ? sx * 1.05 : 1.05;
    double midY = (sy > 1.0) ? sy * 1.05 : 1.05;
    scaleAnim.keyTimes = @[@0.0, @0.5, @1.0];
    scaleAnim.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]
    ];
    scaleAnim.values = @[
        [NSValue valueWithCATransform3D:CATransform3DIdentity],
        [NSValue valueWithCATransform3D:CATransform3DMakeScale(midX, midY, 1.0)],
        [NSValue valueWithCATransform3D:CATransform3DMakeScale(sx, sy, 1.0)]
    ];
    scaleAnim.removedOnCompletion = NO;
    scaleAnim.fillMode = kCAFillModeBoth;
    scaleAnim.duration = duration;
    [animLayer addAnimation:scaleAnim forKey:@"transform"];

    double cp1 = (double)LPDockPrefFloat(@"firenze-animation-controlp1", 400.0f);
    double cp2 = (double)LPDockPrefFloat(@"firenze-animation-controlp2", 1200.0f);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, CGRectGetMidX(fromRect), CGRectGetMidY(fromRect));
    CGPathAddCurveToPoint(path, NULL,
                          CGRectGetMidX(fromRect), CGRectGetMidY(fromRect) + cp1,
                          CGRectGetMidX(toRect), CGRectGetMidY(toRect) + cp2,
                          CGRectGetMidX(toRect), CGRectGetMidY(toRect));
    CAKeyframeAnimation *posAnim = [CAKeyframeAnimation animationWithKeyPath:@"position"];
    posAnim.path = path;
    posAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    posAnim.removedOnCompletion = NO;
    posAnim.fillMode = kCAFillModeBoth;
    [animLayer addAnimation:posAnim forKey:@"position"];
    CGPathRelease(path);

    CABasicAnimation *monoAnim = [CABasicAnimation animationWithKeyPath:@"filters.colorMonochrome.inputAmount"];
    monoAnim.fromValue = @0;
    monoAnim.toValue = @1;
    monoAnim.removedOnCompletion = NO;
    monoAnim.fillMode = kCAFillModeBoth;
    [animLayer addAnimation:monoAnim forKey:monoAnim.keyPath];

    [CATransaction commit];
    [self setVisible:YES reason:@"fly animation animating in"];
}

- (void)_appStorePurchaseStarted:(id)arg1 {
    NSNotification *note = arg1;
    BOOL isUpgrade = [[note name] isEqualToString:@"kLPAppManagerApplicationStoreUpgrade"];
    LPDownloadingApp *storeApp = [note userInfo][@"kLPAppManagerStoreApplicationKey"];
    if (![self isStoreAppForThisLaunchpad:storeApp]) return;

    if (!isUpgrade) {
        BOOL dragging = (gDragController && [gDragController respondsToSelector:@selector(launchpadDragging)])
            ? [gDragController launchpadDragging] : NO;
        if (dragging) {
            [_rootPage addItemToPurgatory:storeApp];
            [self _ensureIconSizes];
            [storeApp retrieveImageOfLargeSize:_iconSize andMiniSize:_miniIconSize completionBlock:nil];
        } else {
            [self _addItemsToNextAvailableSpace:@[storeApp] firstPage:NULL];
            LPPage *page = [storeApp parentPage];
            if (page) {
                NSUInteger idxInPage = [[page children] indexOfObject:storeApp];
                NSUInteger pageIdx = [[_rootPage children] indexOfObject:page];
                if (idxInPage != NSNotFound) {
                    [_springboard setCurrentPageIndex:pageIdx];
                    [self _ensureIconSizes];
                    [self registerObservationOfItem:storeApp];
                    [storeApp retrieveImageOfLargeSize:_iconSize andMiniSize:_miniIconSize completionBlock:^{
                        if ([self visible]) return;
                        BOOL dis = ECDisableActionsBegin();
                        [self setGroupShown:NO];
                        ECDisableActionsEnd(dis);
                        [self->_springboard setValue:[storeApp icon] forKey:@"icon" ofItem:storeApp];
                        [self layout];
                        CGRect r = [storeApp flyFromRect];
                        if (r.size.width != 0.0 && [storeApp action] == 2 && !self->_appAnimatingIn) {
                            [self _doFlyAnimationIntoSpringboard:storeApp];
                        }
                    }];
                }
            }
        }
    } else {
        LPItem *existing = [note userInfo][@"kLPAppManagerRunnableKey"];
        id parent = [existing parentContainer];
        NSUInteger idx = [[parent children] indexOfObject:existing];
        if (idx != NSNotFound) {
            [[parent children] insertObject:storeApp atIndex:idx];
        }
        [[storeApp children] addObject:existing];
        [_springboard replaceItem:existing withItem:storeApp refetchingContents:YES];
        [self registerObservationOfItem:storeApp];
        [self _ensureIconSizes];
        [storeApp retrieveImageOfLargeSize:_iconSize andMiniSize:_miniIconSize completionBlock:^{
            if ([self visible]) return;
            CGRect r = [storeApp flyFromRect];
            if (r.size.width != 0.0 && [storeApp flyFromImage] != nil && !self->_appAnimatingIn) {
                [self _doAnimationToLaunchPadIcon:storeApp];
            }
        }];
    }
}

- (void)_processCompleteStoreItems {
    if (_appAnimatingIn) return;
    if (gDragController && [gDragController respondsToSelector:@selector(launchpadDragging)] &&
        [gDragController launchpadDragging]) {
        return;
    }

    BOOL didReplace = NO;
    for (LPDownloadingApp *dl in _delayedStoreItems) {
        LPRunnable *rep = [dl representedRunnable];
        if (!rep) {
            [self _addItemToRemove:dl];
        } else {
            id parent = [dl parentContainer];
            NSUInteger idx = [[parent children] indexOfObject:dl];
            [self registerObservationOfItem:rep];
            [self _requestImagesForRunnable:rep];
            if (idx != NSNotFound) {
                [[parent children] insertObject:rep atIndex:idx];
            }
            [[parent children] removeObject:dl];
            [_springboard replaceItem:dl withItem:rep refetchingContents:YES];
            if (![rep icon]) {
                [rep setIcon:[dl icon]];
                [rep setMiniIcon:[dl miniIcon]];
            }
            [rep setRecentlyAdded:YES];
            [rep setIsBeta:[dl isBeta]];
            [self unregisterObservationOfItem:dl];
            [self _postChangedNotification];
            didReplace = YES;
        }
    }
    [_delayedStoreItems removeAllObjects];
    if (didReplace) {
        [self bounceDockIcon];
    }
}

- (void)_appStorePurchaseDone:(id)arg1 {
    LPDownloadingApp *storeApp = [arg1 userInfo][@"kLPAppManagerStoreApplicationKey"];
    if (![self isStoreAppForThisLaunchpad:storeApp]) return;
    if ([storeApp root] != nil) {
        if (!_delayedStoreItems) {
            _delayedStoreItems = [[NSMutableSet alloc] initWithCapacity:0];
        }
        [_appsWithDeletionAction removeObject:storeApp];
        [_delayedStoreItems addObject:storeApp];
        [self _processCompleteStoreItems];
    }
}

- (void)_appStoreLoginRequested:(id)arg1 {
    (void)arg1;
    if (_resumedDownloadingApp && [self visible]) {
        [self setVisible:NO reason:@"App Store login requested"];
    }
}

- (void)_appManagerInvalidated:(id)arg1 {
    (void)arg1;
    [self _rebuildStateFromDisk];
}

- (void)_displayLoadingLayer {
    if (_loadingLayer) return;

    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 60.0, NULL);
    _loadingContainerLayer = [[CALayer alloc] init];
    [_loadingContainerLayer setAllowsGroupBlending:NO];
    [_layer addSublayer:_loadingContainerLayer];

    _loadingLayer = [[ECShadowTextLayer alloc] init];
    NSString *loadingStr = [[NSBundle mainBundle] localizedStringForKey:@"LAUNCH_PAD_LOADING" value:@"Loading…" table:nil];
    [_loadingLayer setString:loadingStr];
    [_loadingLayer setFontSize:60.0];

    CGColorRef fg = CGColorCreateGenericGray(0.20392156862745098, 1.0);
    [_loadingLayer setForegroundColor:fg];
    CGColorRelease(fg);
    [_loadingLayer setCompositingFilter:@"plusL"];

    CGColorRef sh = CGColorCreateGenericGray(0.0, 0.2);
    [_loadingLayer setTextShadowColor:(__bridge id)sh];
    CGColorRelease(sh);
    [_loadingLayer setTextShadowOffset:CGSizeMake(0.0, -1.0)];
    [_loadingLayer setTextShadowBlur:2.0];

    float scale = LPDisplayScaleFactor([self display]);
    [_loadingLayer setContentsScale:(CGFloat)scale];
    if (font) {
        [_loadingLayer setFont:(void *)font];
        CFRelease(font);
    }

    [[_springboard layer] setHidden:YES];
    [_loadingContainerLayer addSublayer:_loadingLayer];
    [self layout];
}

- (void)_removeLoadingLayer {
    if (!_loadingLayer) return;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        BOOL dis = ECDisableActionsBegin();
        [self->_loadingLayer removeFromSuperlayer];
        [self->_loadingContainerLayer removeFromSuperlayer];
        self->_loadingLayer = nil;
        self->_loadingContainerLayer = nil;
        ECDisableActionsEnd(dis);
    }];
    [[_springboard layer] setHidden:NO];
    [_loadingLayer setOpacity:0.0f];
    [CATransaction commit];
}

- (void)_checkPurgatoryItemsAndAddBackIn {
    Class appClass = [LPApp class];
    NSArray *purgatory = [_rootPage allPurgatoryItems];
    for (LPItem *item in purgatory) {
        if ([item isKindOfClass:appClass]) {
            LPApp *app = (LPApp *)item;
            [app resolveURLFromBookMark:YES url:^(NSURL *url) {
                if (url && ![app notFound]) {
                    [self _addItemsToNextAvailableSpace:@[app] firstPage:NULL];
                } else {
                    [self _addItemToRemove:app];
                }
            }];
        } else {
            [self _addItemsToNextAvailableSpace:@[item] firstPage:NULL];
        }
    }
    [_rootPage purgePurgatory];
}

- (void)_setupApplicationSources:(BOOL)arg1 {
    _startTime = CACurrentMediaTime();

    // Standalone Launchpad Revived database path (does not corrupt macOS Dock's protected container)
    NSString *appSupport = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dbDir = [appSupport stringByAppendingPathComponent:@"LaunchpadRevived"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dbDir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSString *dbPath = [dbDir stringByAppendingPathComponent:@"db"];
    _appManager = [[LPAppManager alloc] initAtPath:dbPath readOnly:NO];
    if (!_appManager) {
        _appManager = [LPAppManager sharedManager];
    }

    [_appManager roots:^(LPRoot *rootPage) {
        self->_rootPage = rootPage;
        [self->_rootPage addObserver:self
                          forKeyPath:@"progress"
                             options:NSKeyValueObservingOptionInitial
                             context:&kSpringboardRootProgressContext];
        NSArray *sourcePaths = [[self->_appManager sources] valueForKey:@"path"];
        NSUInteger maxPerPage = gSpringboardRows * gSpringboardColumns;
        self->_appLayout = [[LPLayout alloc] initWithRootPage:self->_rootPage
                                                      sources:sourcePaths
                                              maxItemsPerPage:maxPerPage
                                             maxItemsPerGroup:maxPerPage];
        if (self->_rebuildingModel) {
            self->_rebuildingModel = 0;
            [[self->_springboard layer] setFilters:nil];
        }
        if (![self->_appManager sourcesStillScanning]) {
            [self _handleInitialSourceScanCompletion];
        }
    }];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(_runnableAdded:) name:@"kLPAppManagerRunnableAdded" object:_appManager];
    [nc addObserver:self selector:@selector(_runnableRemoved:) name:@"kLPAppManagerRunnableDeleted" object:_appManager];
    [nc addObserver:self selector:@selector(_appStorePurchaseStarted:) name:@"kLPAppManagerApplicationStorePurchase" object:_appManager];
    [nc addObserver:self selector:@selector(_appStorePurchaseStarted:) name:@"kLPAppManagerApplicationStoreUpgrade" object:_appManager];
    [nc addObserver:self selector:@selector(_appStorePurchaseDone:) name:@"kLPAppManagerApplicationStorePurchaseComplete" object:_appManager];
    [nc addObserver:self selector:@selector(_appStorePurchaseDone:) name:@"kLPAppManagerApplicationStorePurchaseRemove" object:_appManager];
    [nc addObserver:self selector:@selector(_appStoreLoginRequested:) name:@"kLPAppManagerApplicationStoreLoginRequestedNotification" object:_appManager];
    [nc addObserver:self selector:@selector(_appManagerInvalidated:) name:@"kLPAppManagerInvalidatedNotification" object:_appManager];

    [_appManager addObserver:self
                  forKeyPath:@"sourcesStillScanning"
                     options:NSKeyValueObservingOptionInitial
                     context:&kSpringboardSourcesScanningContext];

    if (arg1) {
        [self _displayLoadingLayer];
    }
}

static void LPCollectRunnablesFromContainer(id container, NSMutableArray *out) {
    if (!container || ![container respondsToSelector:@selector(children)]) return;
    for (id child in [[container children] copy]) {
        if ([child isKindOfClass:[LPRunnable class]]) {
            [out addObject:child];
        } else if ([child respondsToSelector:@selector(children)]) {
            LPCollectRunnablesFromContainer(child, out);
        }
    }
}

- (void)refreshAppearanceIcons {
    for (id item in _observedItems.copy)
        if ([item isKindOfClass:LPApp.class]) [item refreshAppearanceIcons];
}

- (void)clearIconCache {
    LPStorage *storage = [_appManager storage];
    if ([storage respondsToSelector:@selector(clearAllCachedImages)]) {
        [storage clearAllCachedImages];
    }

    float scaleFactor = LPDisplayScaleFactor([self display]);
    if (scaleFactor < 1.0f) scaleFactor = 1.0f;
    unsigned long long largeSz = (_iconSize > 0) ? (unsigned long long)llround((double)_iconSize * (double)scaleFactor) : 256;
    unsigned long long miniSz = (_miniIconSize > 0) ? (unsigned long long)llround((double)_miniIconSize * (double)scaleFactor) : 60;

    NSMutableArray *runnables = [NSMutableArray array];
    if (_rootPage) {
        LPCollectRunnablesFromContainer(_rootPage, runnables);
    }

    for (LPRunnable *r in runnables) {
        [r setIcon:nil];
        [r setMiniIcon:nil];
        [r _retrieveImageOfLargeSize:largeSz andMiniSize:miniSz force:YES];
    }

    [_springboard purgeItemContents:NO];
    [_springboard reloadItemContents:NO];
}

- (void)_rebuildStateFromDisk {
    [_springboard setCurrentPageIndex:0];
    if (_appManager) {
        [_appManager removeObserver:self forKeyPath:@"sourcesStillScanning"];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc removeObserver:self name:@"kLPAppManagerRunnableAdded" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerRunnableDeleted" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerApplicationStorePurchase" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerApplicationStoreUpgrade" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerApplicationStorePurchaseComplete" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerApplicationStorePurchaseRemove" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerApplicationStoreLoginRequestedNotification" object:_appManager];
        [nc removeObserver:self name:@"kLPAppManagerInvalidatedNotification" object:_appManager];
    }
    LPAppManager *oldManager = _appManager;
    _appManager = nil;
    _appLayout = nil;

    NSSet *observedCopy = [_observedItems copy];
    for (id item in observedCopy) {
        [self unregisterObservationOfItem:item];
    }
    [_observedItems removeAllObjects];

    if (_rootPage) {
        [_rootPage removeObserver:self forKeyPath:@"progress" context:&kSpringboardRootProgressContext];
        _rootPage = nil;
    }
    _scanningComplete = 0;
    [oldManager invalidate];
    [self _setupApplicationSources:NO];
}

- (void)_refreshItem:(id)arg1 property:(id)arg2 {
    if ([arg1 isKindOfClass:[LPPage class]]) return;
    NSString *prop = arg2;

    if (!_visible) {
        if (!_staleProperties) {
            _staleProperties = [NSMapTable weakToStrongObjectsMapTable];
        }
        NSMutableSet *props = [_staleProperties objectForKey:arg1];
        if (!props) {
            props = [NSMutableSet set];
            [_staleProperties setObject:props forKey:arg1];
        }
        [props addObject:prop];
        return;
    }

    id val = [arg1 valueForKey:prop];
    if ([prop isEqualToString:@"statusString"]) {
        if (!val) val = [arg1 title];
        prop = @"title";
    } else if ([prop isEqualToString:@"statusLabel"]) {
        prop = @"status";
    } else if ([prop isEqualToString:@"progress"]) {
        NSString *fmt = [[NSBundle mainBundle] localizedStringForKey:@"%@ of %@" value:@"" table:nil];
        float progVal = -1.0f;
        NSString *progStr = @"";
        if (LPObjectConformsToItemProgress(arg1)) {
            id<LPItemProgressBridge> progItem = (id<LPItemProgressBridge>)arg1;
            progVal = [progItem progress];
            double totalBytes = [progItem progressTotalBytes];
            double dlBytes = [progItem progressDownloadedBytes];
            if (totalBytes > 0.0) {
                progStr = LPFormatByteProgress(totalBytes, dlBytes, fmt);
            }
        }
        val = @{
            @"progressValue": @(progVal),
            @"progressString": progStr ?: @""
        };
    } else if (!val) {
        if ([prop isEqualToString:@"icon"] || [prop isEqualToString:@"miniIcon"]) {
            int sz = [prop isEqualToString:@"icon"] ? (int)_iconSize : (int)_miniIconSize;
            float scale = LPDisplayScaleFactor([self display]);
            ECSizedIconImageCacheEntry *entry = [ECSizedIconImageCache entryWithIcon:nil
                                                                             forSize:sz
                                                                      andScaleFactor:scale];
            val = [entry image];
        }
    }

    [_springboard setValue:val forKey:prop ofItem:arg1];
}

- (void)_uninstallRunnable:(id)arg1 {
    // Wait for uninstall/authorization to complete BEFORE running the icon scale-to-disappear
    // animation so cancelling authorization never makes an icon disappear and reappear awkwardly.
    [self uninstallRunnable:arg1 withResult:^(BOOL succeeded) {
        // Hold a brief cooldown after auth dismisses so any transient activation/resign-key
        // notification as SecurityAgent closes cannot dismiss Launchpad.
        [self extendDeletionAuthCooldown:0.6];
        if (succeeded) {
            // Keep arg1 in _appsWithDeletionAction during the first _addItemToRemove: so
            // _removeAllRemovedItems triggers the authentic scale-to-disappear animation,
            // then remove from _appsWithDeletionAction and finalize forgetting it.
            if ([arg1 parentPage] != [self->_rootPage purgatory]) {
                [self _addItemToRemove:arg1];
            }
            [self->_appsWithDeletionAction removeObject:arg1];
            [self _addItemToRemove:arg1];
        } else {
            [self->_appsWithDeletionAction removeObject:arg1];
        }
    }];
}

- (unsigned long long)_wordFromTitle:(id)arg1 matchesTerm:(id)arg2 {
    NSString *title = arg1;
    NSString *term = arg2;
    if (!title || !term) return NSNotFound;

    unsigned long long (^matchBlock)(NSString *) = ^unsigned long long(NSString *candidate) {
        NSMutableArray<NSString *> *rawWords = [NSMutableArray array];
        [candidate enumerateSubstringsInRange:NSMakeRange(0, candidate.length)
                                      options:(NSStringEnumerationByWords | NSStringEnumerationLocalized)
                                   usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
                                       (void)substringRange; (void)enclosingRange; (void)stop;
                                       if (!substring) return;
                                       NSString *split = [substring stringByReplacingOccurrencesOfString:@"([a-z])([A-Z])"
                                                                                              withString:@"$1 $2"
                                                                                                 options:NSRegularExpressionSearch
                                                                                                   range:NSMakeRange(0, substring.length)];
                                       NSArray<NSString *> *parts = (split && split.length > 0)
                                           ? [split componentsSeparatedByString:@" "]
                                           : @[substring];
                                       [rawWords addObjectsFromArray:parts];
                                   }];

        // Merge consecutive single uppercase letters into acronym tokens
        NSMutableArray<NSString *> *words = [NSMutableArray arrayWithCapacity:rawWords.count];
        NSCharacterSet *upperSet = [NSCharacterSet uppercaseLetterCharacterSet];
        NSString *accum = nil;
        for (NSString *w in rawWords) {
            if (w.length == 1 && [w rangeOfCharacterFromSet:upperSet].length != 0) {
                accum = accum ? [accum stringByAppendingString:w] : w;
            } else {
                if (accum.length > 0) {
                    [words addObject:accum];
                    accum = nil;
                }
                [words addObject:w];
            }
        }
        if (accum.length > 0) {
            [words addObject:accum];
        }

        const NSStringCompareOptions opts = (NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch);

        // 1) Prefix match on full title
        NSRange fullRange = [candidate rangeOfString:term options:opts];
        if (fullRange.location == 0 && fullRange.length != 0) {
            return 1;
        }

        // 2) Prefix match on any word
        NSUInteger idx = 0;
        for (NSString *w in words) {
            NSRange r = [w rangeOfString:term options:opts];
            if (r.location == 0 && r.length != 0) {
                if (idx != NSNotFound) return (unsigned long long)idx;
                break;
            }
            idx++;
        }

        // 3) Acronym match (each character of space-stripped term prefixes consecutive words)
        NSString *termNoSpace = [term stringByReplacingOccurrencesOfString:@" " withString:@""];
        NSUInteger termLen = termNoSpace.length;
        if (termLen >= 2 && words.count >= termLen) {
            BOOL allMatch = YES;
            for (NSUInteger i = 0; i < termLen; i++) {
                NSString *ch = [termNoSpace substringWithRange:NSMakeRange(i, 1)];
                NSRange r = [words[i] rangeOfString:ch options:opts];
                if (r.location != 0 || r.length == 0) {
                    allMatch = NO;
                    break;
                }
            }
            if (allMatch) {
                return (unsigned long long)(NSNotFound + termLen);
            }
        }

        // 4) Prefix match of candidate or space-stripped candidate against space-stripped term
        NSRange r2 = [candidate rangeOfString:termNoSpace options:opts];
        if (r2.location == 0 && r2.length != 0) {
            return 1;
        }
        NSString *candNoSpace = [candidate stringByReplacingOccurrencesOfString:@" " withString:@""];
        NSRange r3 = [candNoSpace rangeOfString:termNoSpace options:opts];
        if (r3.location == 0 && r3.length != 0) {
            return 1;
        }
        return NSNotFound;
    };

    unsigned long long result = matchBlock(title);
    if (result == NSNotFound) {
        result = matchBlock([title lowercaseString]);
    }
    return result;
}

- (id)searchResultsForTerm:(id)arg1 {
    NSMutableArray *results = [NSMutableArray array];
    Class runnableClass = [LPRunnable class];
    [_rootPage iterateChildren:^(LPItem *item) {
        if (![item isKindOfClass:runnableClass]) return;
        LPRunnable *r = (LPRunnable *)item;
        if ([r notFound]) return;
        NSString *title = [r title];
        if ([self _wordFromTitle:title matchesTerm:arg1] != NSNotFound) {
            [results addObject:r];
        } else {
            NSString *fileTitle = [[[[r lastURL] path] lastPathComponent] stringByDeletingPathExtension];
            if (fileTitle && ![fileTitle isEqualToString:title]) {
                if ([self _wordFromTitle:fileTitle matchesTerm:arg1] != NSNotFound) {
                    [results addObject:r];
                }
            }
        }
    }];
    return results;
}

- (void)searchTextChanged:(id)arg1 {
    _searching = 1;
    _searchPages = nil;

    NSArray *results = [self searchResultsForTerm:arg1];
    _searchPages = [[NSMutableArray alloc] initWithCapacity:0];
    NSUInteger maxPerPage = gSpringboardColumns * gSpringboardRows;
    if (maxPerPage == 0) maxPerPage = 35;

    NSMutableArray *curItems = nil;
    NSUInteger countOnPage = 0;
    for (id item in results) {
        if (_searchPages.count == 0 || countOnPage >= maxPerPage) {
            curItems = [NSMutableArray arrayWithCapacity:0];
            SBSearchPage *page = [[SBSearchPage alloc] initWithItems:curItems];
            [_searchPages addObject:page];
            countOnPage = 0;
        }
        [curItems addObject:item];
        countOnPage++;
    }

    [_springboard filterUsingItems:results];
}

- (void)searchTextCleared {
    if (!_searching) return;
    _searching = 0;
    _searchPages = nil;
    [_springboard clearFilteredItems];
}

- (void)selectionWillChangeFromItem:(id)arg1 toItem:(id)arg2 inPager:(id)arg3 {
    (void)arg1; (void)arg2; (void)arg3;
}

- (void)selectionDidChangeFromItem:(id)arg1 toItem:(id)arg2 inPager:(id)arg3 {
    (void)arg1; (void)arg2; (void)arg3;
}

- (void)performAction {
    ECSBPager *pager = [_springboard pager];
    if (![self groupShown]) {
        [pager performAction:nil];
    } else {
        ECSBGroup *group = [pager shownGroup];
        if (group) {
            ECSBGroupPager *groupPager = [group groupPager];
            [groupPager performAction:nil];
        }
    }
}

- (void)performCancel {
    if (_gesturing) return;
    if ([_springboard dragging]) {
        [_springboard cancelDrag:YES];
    } else if ([self deleting]) {
        _editCancelled = 1;
        [self setDeleting:NO];
    } else if ([self groupShown]) {
        [self setGroupShown:NO];
    } else if (_searching) {
        [self searchTextCleared];
    } else if ([self visible]) {
        [self setVisible:NO reason:@"perform cancel while visible"];
    }
}

- (void)navigate:(long long)arg1 {
    [_springboard navigate:arg1 withEvent:nil];
}

- (id)containerWindow {
    return _window;
}

- (id)ecspringboard {
    return _springboard;
}

- (id)layer {
    return _layer;
}

- (id)rootGroup {
    return _rootPage;
}

- (float)visibility {
    return _visibility;
}

- (BOOL)visible {
    return _visible != 0;
}

- (BOOL)gesturing {
    return _gesturing;
}

- (BOOL)deferLayout {
    return _deferLayout;
}

- (void)setDeferLayout:(BOOL)arg1 {
    _deferLayout = arg1;
}

@end
