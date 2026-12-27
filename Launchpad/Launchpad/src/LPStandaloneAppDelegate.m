/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#import "LPStandaloneAppDelegate.h"
#import "LPLayoutTransfer.h"
#import "LPAccessibilitySheetController.h"
#import "LPUpdateChecker.h"
#import <sys/file.h>
#import <sys/stat.h>
#import <signal.h>
#import <unistd.h>

typedef struct {
    pid_t pid;
    dev_t dev;
    ino_t ino;
    long long mtimeSec;
    long long mtimeNsec;
    BOOL valid;
} LPInstanceIdentity;

static NSString *LPResolvedExecutablePath(void) {
    NSString *execPath = [[NSBundle mainBundle] executablePath];
    return [execPath stringByResolvingSymlinksInPath] ?: execPath ?: @"";
}

static LPInstanceIdentity LPCurrentInstanceIdentity(NSString **outPath) {
    LPInstanceIdentity ident = {0};
    NSString *path = LPResolvedExecutablePath();
    if (outPath) *outPath = path;
    ident.pid = getpid();
    struct stat st;
    if (path.length > 0 && stat(path.fileSystemRepresentation, &st) == 0) {
        ident.dev = st.st_dev;
        ident.ino = st.st_ino;
        ident.mtimeSec = (long long)st.st_mtimespec.tv_sec;
        ident.mtimeNsec = (long long)st.st_mtimespec.tv_nsec;
        ident.valid = YES;
    }
    return ident;
}

static BOOL LPReadLockIdentity(int fd, LPInstanceIdentity *outIdent, NSString **outPath) {
    if (fd < 0) return NO;
    char buf[4096];
    ssize_t n = pread(fd, buf, sizeof(buf) - 1, 0);
    if (n <= 0) return NO;
    buf[n] = '\0';
    NSString *text = [NSString stringWithUTF8String:buf];
    if (text.length == 0) return NO;

    LPInstanceIdentity ident = {0};
    NSString *path = nil;
    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *key = [line substringToIndex:eq.location];
        NSString *val = [line substringFromIndex:eq.location + 1];
        if ([key isEqualToString:@"pid"]) {
            ident.pid = (pid_t)[val intValue];
        } else if ([key isEqualToString:@"path"]) {
            path = val;
        } else if ([key isEqualToString:@"dev"]) {
            ident.dev = (dev_t)[val longLongValue];
        } else if ([key isEqualToString:@"ino"]) {
            ident.ino = (ino_t)strtoull(val.UTF8String, NULL, 10);
        } else if ([key isEqualToString:@"mtime_sec"]) {
            ident.mtimeSec = [val longLongValue];
        } else if ([key isEqualToString:@"mtime_nsec"]) {
            ident.mtimeNsec = [val longLongValue];
        }
    }
    if (ident.pid <= 1 || path.length == 0) return NO;
    ident.valid = YES;
    if (outIdent) *outIdent = ident;
    if (outPath) *outPath = path;
    return YES;
}

static void LPWriteLockIdentity(int fd, LPInstanceIdentity ident, NSString *path) {
    if (fd < 0) return;
    NSString *content = [NSString stringWithFormat:@"pid=%d\npath=%@\ndev=%lld\nino=%llu\nmtime_sec=%lld\nmtime_nsec=%lld\n",
                         (int)ident.pid,
                         path ?: @"",
                         (long long)ident.dev,
                         (unsigned long long)ident.ino,
                         ident.mtimeSec,
                         ident.mtimeNsec];
    NSData *data = [content dataUsingEncoding:NSUTF8StringEncoding];
    if (ftruncate(fd, 0) == 0 && lseek(fd, 0, SEEK_SET) == 0) {
        ssize_t written = write(fd, data.bytes, data.length);
        (void)written;
        fsync(fd);
    }
}

static BOOL LPReplaceExistingInstance(int lockFD, pid_t existingPID) {
    NSMutableArray<NSNumber *> *targets = [NSMutableArray array];
    pid_t selfPID = getpid();
    if (existingPID > 1 && existingPID != selfPID) {
        [targets addObject:@(existingPID)];
    } else {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (bundleID.length > 0) {
            for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
                if (app.processIdentifier > 1 && app.processIdentifier != selfPID) {
                    [targets addObject:@(app.processIdentifier)];
                }
            }
        }
    }

    for (NSNumber *pidNum in targets) {
        pid_t pid = (pid_t)[pidNum intValue];
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (app) {
            [app terminate];
        } else {
            kill(pid, SIGTERM);
        }
    }

    // Wait up to 1.0s for graceful shutdown, then escalate to SIGTERM and SIGKILL
    for (int i = 0; i < 100; i++) {
        if (flock(lockFD, LOCK_EX | LOCK_NB) == 0) return YES;
        if (i == 40) {
            for (NSNumber *pidNum in targets) {
                kill((pid_t)[pidNum intValue], SIGTERM);
            }
        } else if (i == 80) {
            for (NSNumber *pidNum in targets) {
                kill((pid_t)[pidNum intValue], SIGKILL);
            }
        }
        usleep(25000);
    }
    return flock(lockFD, LOCK_EX | LOCK_NB) == 0;
}

static BOOL LPWasLaunchedAsLoginItem(void) {
    NSAppleEventDescriptor *event = [[NSAppleEventManager sharedAppleEventManager] currentAppleEvent];
    if (!event || event.eventID != kAEOpenApplication) return NO;
    NSAppleEventDescriptor *prop = [event paramDescriptorForKeyword:keyAEPropData];
    return (prop != nil && prop.enumCodeValue == keyAELaunchedAsLogInItem);
}

@implementation LPStandaloneAppDelegate {
    int _lockFD;
    NSString *_launchedExecPath;
    LPInstanceIdentity _launchedIdentity;
    CGRect _lastDisplayBounds;
    CGDirectDisplayID _lastDisplayID;
    LPUpdateChecker *_updateChecker;
    CFTimeInterval _lastCmdQTime;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    BOOL launchedAsLoginItem = LPWasLaunchedAsLoginItem();
    NSArray<NSString *> *launchArgs = [[NSProcessInfo processInfo] arguments];
    BOOL isTestMode = [launchArgs containsObject:@"--verify-dump"] ||
                      [launchArgs containsObject:@"--test-interactions"] ||
                      [launchArgs containsObject:@"--dump-settings-ui"] ||
                      [launchArgs containsObject:@"--test-legacy-uninstall"];

    NSString *currentPath = nil;
    _launchedIdentity = LPCurrentInstanceIdentity(&currentPath);
    _launchedExecPath = [currentPath copy];

    // Ensure single instance via kernel flock (immune to zombies / stale LaunchServices entries).
    // If another instance is running from a different path or an older/replaced binary on disk,
    // cleanly terminate the old instance and take over; if it's the exact same binary, toggle it.
    NSString *appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                            stringByAppendingPathComponent:@"LaunchpadRevived"];
    [[NSFileManager defaultManager] createDirectoryAtPath:appSupport withIntermediateDirectories:YES attributes:nil error:nil];
    _lockFD = -1;
    if (!isTestMode) {
        NSString *lockPath = [appSupport stringByAppendingPathComponent:@".instance.lock"];
        _lockFD = open(lockPath.fileSystemRepresentation, O_CREAT | O_RDWR, 0644);
        if (_lockFD >= 0 && flock(_lockFD, LOCK_EX | LOCK_NB) != 0) {
            LPInstanceIdentity runningIdent = {0};
            NSString *runningPath = nil;
            BOOL hasRunningInfo = LPReadLockIdentity(_lockFD, &runningIdent, &runningPath);
            BOOL sameBinary = hasRunningInfo && _launchedIdentity.valid &&
                              [runningPath isEqualToString:_launchedExecPath] &&
                              runningIdent.dev == _launchedIdentity.dev &&
                              runningIdent.ino == _launchedIdentity.ino &&
                              runningIdent.mtimeSec == _launchedIdentity.mtimeSec &&
                              runningIdent.mtimeNsec == _launchedIdentity.mtimeNsec;
            if (sameBinary) {
                NSLog(@"[Launchpad] Same binary already holds lock (pid=%d); sending toggle notification.", (int)runningIdent.pid);
                close(_lockFD);
                _lockFD = -1;
                [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.mac.launchpad.toggle"
                                                                               object:nil
                                                                             userInfo:nil
                                                                   deliverImmediately:YES];
                [NSApp terminate:nil];
                return;
            }
            NSLog(@"[Launchpad] Replacing existing instance (pid=%d, path=%@) with new binary (%@).",
                  hasRunningInfo ? (int)runningIdent.pid : -1,
                  runningPath ?: @"<legacy>",
                  _launchedExecPath);
            if (!LPReplaceExistingInstance(_lockFD, hasRunningInfo ? runningIdent.pid : 0)) {
                NSLog(@"[Launchpad] Failed to acquire instance lock after terminating previous instance; exiting.");
                close(_lockFD);
                _lockFD = -1;
                [NSApp terminate:nil];
                return;
            }
        }
        if (_lockFD >= 0) {
            LPWriteLockIdentity(_lockFD, _launchedIdentity, _launchedExecPath);
        }
    }
    NSLog(@"[Launchpad] Starting standalone Launchpad (pid=%d)...", getpid());

    // Initialize Dock's exact Springboard globals
    LPInitSpringboardGlobals();

    // Instantiate Apple's decompiled LPSpringboard!
    self.springboard = [[LPSpringboard alloc] initWithEnvironment:nil];
    gActiveSpringboard = self.springboard;
    [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:NULL];
    [self.springboard start];
    [self.springboard activate];

    // Wire up 5-finger trackpad pinch, Hot Corners, and F4/Launchpad key!
    self.triggers = [[LPSystemTriggers alloc] initWithSpringboard:self.springboard];
    [self.triggers start];

    // Listen for remote toggle notifications (from clicking Launchpad.app again or CLI)
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(_handleToggleNotification:)
                                                            name:@"com.mac.launchpad.toggle"
                                                          object:nil];

    // Monitor display reconfiguration (only fire displayChanged when actual display ID or resolution changes,
    // NOT when visibleFrame shifts due to Menu Bar / Dock presentation options!)
    _lastDisplayID = [self.springboard display];
    _lastDisplayBounds = CGDisplayBounds(_lastDisplayID);
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_screenParamsChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification
                                               object:nil];

    // Setup main menu (for Cmd+, Settings & Cmd+Q Quit) and status bar item
    [self _setupMainMenu];
    [self _setupStatusItem];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_menuOpenSettings:)
                                                 name:@"com.mac.launchpad.openSettings"
                                               object:nil];

    // Dismiss Launchpad immediately when the user switches apps, launches an app from Dock/Spotlight,
    // or brings up Spotlight / Cmd+Tab App Switcher.
    if (!isTestMode) {
        NSNotificationCenter *wsNC = [[NSWorkspace sharedWorkspace] notificationCenter];
        [wsNC addObserver:self
                 selector:@selector(_workspaceDidActivateApplication:)
                     name:NSWorkspaceDidActivateApplicationNotification
                   object:nil];
        [wsNC addObserver:self
                 selector:@selector(_workspaceWillLaunchApplication:)
                     name:NSWorkspaceWillLaunchApplicationNotification
                   object:nil];
        NSWindow *overlayWin = [[self.springboard containerWindow] respondsToSelector:@selector(nsWindow)]
            ? [(id)[self.springboard containerWindow] performSelector:@selector(nsWindow)]
            : nil;
        if (overlayWin) {
            [[NSNotificationCenter defaultCenter] addObserver:self
                                                     selector:@selector(_overlayWindowDidResignKey:)
                                                         name:NSWindowDidResignKeyNotification
                                                       object:overlayWin];
        }
    }

    // If launched interactively (not --background and not auto-started as a Login Item),
    // show Launchpad after initial scan/layout — UNLESS a legacy Dock-replacement Launchpad
    // install is detected, in which case prompt cleanly first without flashing the overlay!
    NSArray<NSString *> *args = [[NSProcessInfo processInfo] arguments];
    BOOL startHidden = [args containsObject:@"--background"] || launchedAsLoginItem;
    if ([args containsObject:@"--test-legacy-uninstall"]) {
        BOOL detectedBefore = [self _hasLegacyDockReplacementInstall];
        NSLog(@"[LEGACY TEST] detectedBefore=%d", detectedBefore);
        BOOL ok = NO;
        if (detectedBefore) {
            ok = [self _performLegacyUninstallInteractive:NO];
        }
        BOOL detectedAfter = [self _hasLegacyDockReplacementInstall];
        NSLog(@"[LEGACY TEST] uninstallOK=%d detectedAfter=%d", ok, detectedAfter);
        [NSApp terminate:nil];
        return;
    }
    if ([args containsObject:@"--test-interactions"]) {
        [self _runInteractionTests];
        return;
    }
    NSUInteger verifyIdx = [args indexOfObject:@"--verify-dump"];
    if (verifyIdx != NSNotFound && verifyIdx + 1 < args.count) {
        NSString *dumpDir = args[verifyIdx + 1];
        [self _runVisualVerificationToDirectory:dumpDir];
        return;
    }
    NSUInteger settingsDumpIdx = [args indexOfObject:@"--dump-settings-ui"];
    if (settingsDumpIdx != NSNotFound && settingsDumpIdx + 1 < args.count) {
        NSString *dumpDir = args[settingsDumpIdx + 1];
        [self _dumpSettingsUIToDirectory:dumpDir];
        return;
    }
    if (!isTestMode && [self _hasLegacyDockReplacementInstall]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self _checkForLegacyInstallationAndShowAfter:!startHidden];
        });
    } else if (!startHidden) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.springboard showForReason:1];
        });
    }
}

- (void)_sendSyntheticCGEvent:(CGEventRef)cgEv {
    if (!cgEv) return;
    WALayerKitWindow *win = self.springboard->_window;
    CALayer *modalLayer = [self.springboard modalEventLayer] ?: [win layer];
    ECModalEventController *modal = [ECModalEventController sharedController];
    __autoreleasing id winArr[1] = { win };
    __autoreleasing id layerArr[1] = { modalLayer };
    [modal handleEvent:(__bridge id)cgEv windows:winArr topLayers:layerArr windowCount:1];
}

- (void)_sendKey:(CGKeyCode)kc unicode:(NSString *)str flags:(CGEventFlags)flags {
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, kc, true);
    CGEventSetFlags(down, flags);
    if (str.length > 0) {
        unichar chars[8] = {0};
        NSUInteger len = MIN(str.length, 8UL);
        [str getCharacters:chars range:NSMakeRange(0, len)];
        CGEventKeyboardSetUnicodeString(down, (UniCharCount)len, chars);
    }
    [self _sendSyntheticCGEvent:down];
    CFRelease(down);

    CGEventRef up = CGEventCreateKeyboardEvent(NULL, kc, false);
    CGEventSetFlags(up, flags);
    [self _sendSyntheticCGEvent:up];
    CFRelease(up);
}

- (void)_sendClickAtGlobalPoint:(CGPoint)pt {
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, pt, kCGMouseButtonLeft);
    CGEventSetIntegerValueField(down, kCGMouseEventClickState, 1);
    [self _sendSyntheticCGEvent:down];
    CFRelease(down);

    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, pt, kCGMouseButtonLeft);
    CGEventSetIntegerValueField(up, kCGMouseEventClickState, 1);
    [self _sendSyntheticCGEvent:up];
    CFRelease(up);
}

- (void)_runInteractionTests {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.springboard showForReason:1];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        int failures = 0;
        ECSBSpringboard *ecsb = [self.springboard ecspringboard];
        ECSBPager *pager = [ecsb pager];
        WALayerKitWindow *win = self.springboard->_window;

        // 1. Visible check
        BOOL vis = [self.springboard visible];
        NSLog(@"[TEST 1] Visible on launch: %@ (pages=%lu)", vis ? @"PASS" : @"FAIL", (unsigned long)[ecsb numberOfPagesForPager:pager]);
        if (!vis || [ecsb numberOfPagesForPager:pager] < 1) failures++;

        // 2. Typing directly filters search bar!
        [self _sendKey:8 unicode:@"c" flags:0];
        [self _sendKey:0 unicode:@"a" flags:0];
        [self _sendKey:37 unicode:@"l" flags:0];
        // Wait 0.3s for ECSBLayer's 150ms debounced search timer
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            int f = failures;
            ECSBLayer *sbLayer = (ECSBLayer *)[ecsb layer];
            NSString *searchStr = [sbLayer->_searchTextInputLayer stringValue];
            BOOL isFiltering = [ecsb filtering];
            NSLog(@"[TEST 2] Live keyboard typing -> search='%@' filtering=%d: %@",
                  searchStr, isFiltering, ([searchStr isEqualToString:@"cal"] && isFiltering) ? @"PASS" : @"FAIL");
            if (![searchStr isEqualToString:@"cal"] || !isFiltering) f++;

            // 3. Escape clears search first (stays visible)
            [self _sendKey:53 unicode:@"\x1b" flags:0];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                int f2 = f;
                BOOL cleared = ![ecsb filtering] && [self.springboard visible];
                NSLog(@"[TEST 3] Escape clears search while staying open: %@ (filtering=%d visible=%d)",
                      cleared ? @"PASS" : @"FAIL", [ecsb filtering], [self.springboard visible]);
                if (!cleared) f2++;

                // 4. Arrow key selects an item on grid
                [self _sendKey:124 unicode:@"" flags:0]; // Right arrow
                id selItem = [ecsb selectedItem];
                NSLog(@"[TEST 4] Arrow key navigation selects item: %@ (%@)",
                      selItem ? @"PASS" : @"FAIL", selItem);
                if (!selItem) f2++;

                // 5. Click on a folder icon on page 0 -> opens folder!
                ECSBPage *p0 = [ecsb currentPage];
                ECGridLayer *gridLayer = (ECGridLayer *)p0->_layer;
                ECSBItemLayer *groupLayer = nil;
                for (CALayer *sub in gridLayer->_itemsLayer.sublayers) {
                    if ([sub isKindOfClass:[ECSBGroupItemLayer class]]) {
                        groupLayer = (ECSBItemLayer *)sub;
                        break;
                    }
                }
                if (groupLayer) {
                    CGRect inRoot = [groupLayer convertRect:groupLayer.bounds toLayer:[win layer]];
                    CGPoint centerLocal = CGPointMake(CGRectGetMidX(inRoot), CGRectGetMidY(inRoot));
                    CGPoint globalPt = [win convertPointToGlobal:centerLocal];
                    [self _sendClickAtGlobalPoint:globalPt];
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    int f3 = f2;
                    BOOL grpOpen = [self.springboard groupShown];
                    NSLog(@"[TEST 5] Clicking folder icon opens folder: %@ (groupShown=%d)",
                          grpOpen ? @"PASS" : @"FAIL", grpOpen);
                    if (!grpOpen) f3++;

                    // 6. Clicking outside open folder closes it!
                    [self _sendClickAtGlobalPoint:CGPointMake(40, 40)];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        int f4 = f3;
                        BOOL grpClosed = ![self.springboard groupShown];
                        NSLog(@"[TEST 6] Clicking outside closes folder: %@ (groupShown=%d)",
                              grpClosed ? @"PASS" : @"FAIL", [self.springboard groupShown]);
                        if (!grpClosed) f4++;

                        // 7. Option key triggers jiggle/deleting mode
                        CGEventRef optDown = CGEventCreate(NULL);
                        CGEventSetType(optDown, kCGEventFlagsChanged);
                        CGEventSetFlags(optDown, kCGEventFlagMaskAlternate);
                        [self _sendSyntheticCGEvent:optDown];
                        CFRelease(optDown);
                        BOOL deletingOn = [self.springboard deleting];
                        CGEventRef optUp = CGEventCreate(NULL);
                        CGEventSetType(optUp, kCGEventFlagsChanged);
                        CGEventSetFlags(optUp, 0);
                        [self _sendSyntheticCGEvent:optUp];
                        CFRelease(optUp);
                        BOOL deletingOff = ![self.springboard deleting];
                        NSLog(@"[TEST 7] Option key jiggle/delete mode on=%d off=%d: %@",
                              deletingOn, deletingOff, (deletingOn && deletingOff) ? @"PASS" : @"FAIL");
                        if (!deletingOn || !deletingOff) f4++;

                        // 8. Click pagination dot 2 -> switches to page 1, then back to page 0
                        ECSBLayer *sbL = (ECSBLayer *)[ecsb layer];
                        ECPagerControlLayer *ctrl = sbL ? sbL->_controlLayer : nil;
                        if (ctrl && ctrl.sublayers.count >= 2) {
                            CALayer *dot1 = ctrl.sublayers[1];
                            CGRect r = [dot1 convertRect:dot1.bounds toLayer:[win layer]];
                            CGPoint gPt = [win convertPointToGlobal:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r))];
                            [self _sendClickAtGlobalPoint:gPt];
                        }
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            int f5 = f4;
                            BOOL onPage1 = ([ecsb currentPageIndex] == 1);
                            NSLog(@"[TEST 8] Clicking pagination dot 2 switches page: %@ (currentPage=%lu)",
                                  onPage1 ? @"PASS" : @"FAIL", (unsigned long)[ecsb currentPageIndex]);
                            if (!onPage1) f5++;

                            // Back to page 0 and test real mouse drag capture on icon 0
                            [ecsb setCurrentPageIndex:0];
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                int f6 = f5;
                                ECSBPage *page0 = [ecsb currentPage];
                                ECGridLayer *gl = (ECGridLayer *)page0->_layer;
                                BOOL dragStarted = NO;
                                if (gl->_itemsLayer.sublayers.count >= 2) {
                                    CALayer *i0 = gl->_itemsLayer.sublayers[0];
                                    CGRect r0 = [i0 convertRect:i0.bounds toLayer:[win layer]];
                                    CGPoint pStart = [win convertPointToGlobal:CGPointMake(CGRectGetMidX(r0), CGRectGetMidY(r0))];
                                    CGPoint pMid = CGPointMake(pStart.x + 25.0, pStart.y + 10.0);
                                    CGEventRef md = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, pStart, kCGMouseButtonLeft);
                                    CGEventSetIntegerValueField(md, kCGMouseEventClickState, 1);
                                    [self _sendSyntheticCGEvent:md]; CFRelease(md);
                                    CGEventRef dr1 = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDragged, pMid, kCGMouseButtonLeft);
                                    [self _sendSyntheticCGEvent:dr1]; CFRelease(dr1);
                                    dragStarted = [self.springboard dragging];
                                    CGEventRef mu = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, pStart, kCGMouseButtonLeft);
                                    [self _sendSyntheticCGEvent:mu]; CFRelease(mu);
                                }
                                NSLog(@"[TEST 9] Mouse drag activates ECSBDragCapture: %@ (dragStarted=%d)",
                                      dragStarted ? @"PASS" : @"FAIL", dragStarted);
                                if (!dragStarted) f6++;

                                // 10. Launch zoom animation Y-coordinate check (must match icon rect in rootLayer, NOT vertically flipped!)
                                BOOL zoomYPass = NO;
                                CGRect iconRootRect = CGRectZero;
                                CGRect animFrame = CGRectZero;
                                {
                                    ECSBPage *p0 = [ecsb currentPage];
                                    ECGridLayer *g0 = (ECGridLayer *)p0->_layer;
                                    ECSBItemLayer *topAppLayer = nil;
                                    for (ECSBItemLayer *il in g0->_itemLayers) {
                                        if (![il isGroupItem] && [[il item] clientItem]) {
                                            topAppLayer = il;
                                            break;
                                        }
                                    }
                                    if (topAppLayer) {
                                        id clientItem = [[topAppLayer item] clientItem];
                                        iconRootRect = [ecsb globalBoundsOfIconForItem:clientItem];
                                        WALayerKitWindow *win = [self.springboard containerWindow];
                                        CALayer *root = [win layer];
                                        NSUInteger beforeCount = root.sublayers.count;
                                        CGRect localTo = win ? [win convertRectFromGlobal:CGRectZero] : CGRectZero;
                                        id icon = [clientItem respondsToSelector:@selector(icon)] ? [clientItem icon] : nil;
                                        if (icon) {
                                            [self.springboard performOpenAnimationForRunnable:clientItem
                                                                                    withImage:icon
                                                                                      atFrame:iconRootRect
                                                                                      toFrame:localTo];
                                            if (root.sublayers.count > beforeCount) {
                                                CALayer *animLayer = root.sublayers.lastObject;
                                                animFrame = animLayer.frame;
                                                CGPoint iconCenter = CGPointMake(CGRectGetMidX(iconRootRect), CGRectGetMidY(iconRootRect));
                                                CGPoint animCenter = CGPointMake(CGRectGetMidX(animFrame), CGRectGetMidY(animFrame));
                                                zoomYPass = (fabs(animCenter.x - iconCenter.x) < 1.0 &&
                                                             fabs(animCenter.y - iconCenter.y) < 1.0 &&
                                                             animCenter.y > root.bounds.size.height * 0.5);
                                                [animLayer removeFromSuperlayer];
                                            }
                                        }
                                    }
                                }
                                NSLog(@"[TEST 10] Launch zoom animation frame matches icon (not Y-flipped): %@ (icon=%@ anim=%@)",
                                      zoomYPass ? @"PASS" : @"FAIL",
                                      NSStringFromRect(NSRectFromCGRect(iconRootRect)),
                                      NSStringFromRect(NSRectFromCGRect(animFrame)));
                                if (!zoomYPass) f6++;

                                // 11. Repeated folder enter/leave 5x (regression check for retain cycle / empty folder)
                                __block int folderFailures = f6;
                                ECSBPage *folderPage = [ecsb currentPage];
                                ECGridLayer *folderPageGrid = (ECGridLayer *)folderPage->_layer;
                                ECSBGroupItemLayer *repeatGrp = nil;
                                for (CALayer *sub in folderPageGrid->_itemsLayer.sublayers) {
                                    if ([sub isKindOfClass:[ECSBGroupItemLayer class]]) {
                                        repeatGrp = (ECSBGroupItemLayer *)sub;
                                        break;
                                    }
                                }
                                __block NSUInteger expectedGroupItems = 0;
                                if (repeatGrp) {
                                    ECSBGroup *g = [repeatGrp group];
                                    for (ECSBPageItem *pi in [[g item] items]) {
                                        expectedGroupItems += [[pi items] count];
                                    }
                                }
                                __block void (^runFolderCycle)(int);
                                __block void (^finishTests)(void) = ^{
                                    // 12. Escape dismisses Launchpad
                                    [self _sendKey:53 unicode:@"\x1b" flags:0];
                                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                        int f7 = folderFailures;
                                        BOOL dismissed = ![self.springboard visible];
                                        NSLog(@"[TEST 12] Escape dismisses Launchpad: %@ (visible=%d)",
                                              dismissed ? @"PASS" : @"FAIL", [self.springboard visible]);
                                        if (!dismissed) f7++;

                                        NSLog(@"[INTERACTION SUITE COMPLETE] failures=%d", f7);
                                        exit(f7 == 0 ? 0 : 1);
                                    });
                                };
                                __block BOOL allCyclesOK = (repeatGrp != nil && expectedGroupItems > 0);
                                runFolderCycle = ^(int cycle) {
                                    if (!repeatGrp || cycle >= 5) {
                                        NSLog(@"[TEST 11] Repeated folder enter/leave (5x) stays populated: %@ (expectedItems=%lu)",
                                              allCyclesOK ? @"PASS" : @"FAIL", (unsigned long)expectedGroupItems);
                                        if (!allCyclesOK) folderFailures++;
                                        finishTests();
                                        return;
                                    }
                                    [pager showGroupForItemLayer:repeatGrp onPage:folderPage selectingFirstItem:NO];
                                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                        ECSBGroup *g = [pager shownGroup];
                                        ECSBGroupPager *gp = [g groupPager];
                                        NSArray *gPages = [gp pages];
                                        ECSBPage *gp0 = [gPages firstObject];
                                        ECSBGridLayer *gl = [gp0 gridLayer];
                                        NSUInteger itemLayersCount = [[gl itemLayers] count];
                                        NSUInteger visibleLayers = 0;
                                        for (ECSBItemLayer *il in [gl itemLayers]) {
                                            if (il.opacity > 0.9f && il.superlayer != nil) visibleLayers++;
                                        }
                                        NSUInteger modelCount = 0;
                                        for (ECSBPageItem *pi in [[g item] items]) modelCount += [[pi items] count];
                                        BOOL cycleOK = ([pager groupShown] && gPages.count > 0 && itemLayersCount > 0 &&
                                                        visibleLayers == itemLayersCount && modelCount == expectedGroupItems);
                                        NSLog(@"  [Folder Cycle %d/5] shown=%d pages=%lu itemLayers=%lu visible=%lu modelItems=%lu -> %@",
                                              cycle + 1, [pager groupShown], (unsigned long)gPages.count,
                                              (unsigned long)itemLayersCount, (unsigned long)visibleLayers,
                                              (unsigned long)modelCount, cycleOK ? @"OK" : @"EMPTY/FAIL");
                                        if (!cycleOK) allCyclesOK = NO;

                                        [pager hideGroup];
                                        // Mix rapid (0.35s, inside 250ms post-hide window!) and normal (0.7s) re-open delays
                                        double waitSec = (cycle % 2 == 0) ? 0.45 : 0.75;
                                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                            runFolderCycle(cycle + 1);
                                        });
                                    });
                                };
                                runFolderCycle(0);
                            });
                        });
                    });
                });
            });
        });
    });
}

- (void)_saveLayer:(CALayer *)layer toPNG:(NSString *)path {
    if (!layer) return;
    [CATransaction flush];
    CGRect bounds = layer.bounds;
    if (CGRectIsEmpty(bounds)) return;
    CGFloat scale = 1.0; // 1x crisp snapshot
    size_t w = (size_t)ceil(bounds.size.width * scale);
    size_t h = (size_t)ceil(bounds.size.height * scale);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) return;
    CGContextSetRGBFillColor(ctx, 0.08, 0.09, 0.11, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    CGContextScaleCTM(ctx, scale, scale);
    [layer renderInContext:ctx];
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!img) return;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
    CGImageRelease(img);
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [png writeToFile:path atomically:YES];
    NSLog(@"[Verify] Saved %@ (%zux%zu, %lu bytes)", path.lastPathComponent, w, h, (unsigned long)png.length);
}

- (void)_runVisualVerificationToDirectory:(NSString *)dumpDir {
    [[NSFileManager defaultManager] createDirectoryAtPath:dumpDir withIntermediateDirectories:YES attributes:nil error:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.springboard showForReason:1];
    });
    // Wait for initial scan + icons + enter animation
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        WALayerKitWindow *win = self.springboard->_window;
        CALayer *root = [win layer];
        NSLog(@"[Verify] visible=%d windowFrame=%@ rootSublayers=%lu sbLayerSublayers=%lu",
              [self.springboard visible],
              NSStringFromRect(NSRectFromCGRect([win frame])),
              (unsigned long)root.sublayers.count,
              (unsigned long)self.springboard->_layer.sublayers.count);
        NSLog(@"[Verify] desktopLayer=%@ contents=%@ filters=%@",
              self.springboard->_desktopLayer,
              self.springboard->_desktopLayer.contents ? @"YES" : @"NO",
              self.springboard->_desktopContainerLayer.filters);
        ECSBSpringboard *ecsb = [self.springboard ecspringboard];
        ECSBPager *pager = [ecsb pager];
        NSLog(@"[Verify] pages=%lu currentPage=%lu iconSize=%llu miniIconSize=%llu cols=%llu rows=%llu",
              (unsigned long)[ecsb numberOfPagesForPager:pager],
              (unsigned long)[ecsb currentPageIndex],
              self.springboard->_iconSize,
              self.springboard->_miniIconSize,
              self.springboard->_numberOfColumnsPerPage,
              self.springboard->_numberOfRowsPerPage);
        [self _saveLayer:root toPNG:[dumpDir stringByAppendingPathComponent:@"01_main_grid.png"]];

        // Page 2
        if ([ecsb numberOfPagesForPager:pager] > 1) {
            [ecsb setCurrentPageIndex:1];
            [ecsb layout];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self _saveLayer:root toPNG:[dumpDir stringByAppendingPathComponent:@"02_page2.png"]];

            // Back to page 0 and test Search (typing into search field so magnifying glass moves cleanly)
            [ecsb setCurrentPageIndex:0];
            ECSBLayer *sbLayer = (ECSBLayer *)[ecsb layer];
            if ([sbLayer respondsToSelector:@selector(searchTextInputLayer)]) {
                ECTextInputLayer *searchInput = [sbLayer searchTextInputLayer];
                [searchInput setHasFocus:YES];
                [searchInput setStringValue:@"Saf"];
            }
            [self.springboard searchTextChanged:@"Saf"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self _saveLayer:root toPNG:[dumpDir stringByAppendingPathComponent:@"03_search.png"]];
                if ([sbLayer respondsToSelector:@selector(searchTextInputLayer)]) {
                    ECTextInputLayer *searchInput = [sbLayer searchTextInputLayer];
                    [searchInput setStringValue:@""];
                    [searchInput setHasFocus:NO];
                }
                [self.springboard searchTextCleared];

                // Test Folder open if any group exists on page 0
                ECSBPage *p0 = [ecsb currentPage];
                ECSBItemLayer *groupLayer = nil;
                ECGridLayer *gridLayer = (ECGridLayer *)p0->_layer;
                for (CALayer *sub in gridLayer->_itemsLayer.sublayers) {
                    if ([sub isKindOfClass:[ECSBGroupItemLayer class]]) {
                        groupLayer = (ECSBItemLayer *)sub;
                        break;
                    }
                }
                if (groupLayer) {
                    [pager showGroupForItemLayer:groupLayer onPage:p0 selectingFirstItem:NO];
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [self _saveLayer:root toPNG:[dumpDir stringByAppendingPathComponent:@"04_folder.png"]];
                    // Activate folder rename to verify ZERO outline box and ZERO vertical shift!
                    ECSBGroup *shownGrp = [pager shownGroup];
                    if (shownGrp) {
                        [shownGrp _showEditLayer:YES];
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self _saveLayer:root toPNG:[dumpDir stringByAppendingPathComponent:@"04b_folder_rename.png"]];
                        if (shownGrp) {
                            [shownGrp _showEditLayer:NO];
                        }
                        // Test fluid gesture visibility physics
                        [self.springboard setVisible:NO slow:NO reason:@"verify"];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            DOCKGestureEvent *evStart = [[DOCKGestureEvent alloc] init];
                            evStart.gesture = 6; evStart.progress = 0.0f; evStart.movedEnough = YES;
                            BOOL started = [self.springboard fluidGestureStart:evStart];
                            DOCKGestureEvent *evMid = [[DOCKGestureEvent alloc] init];
                            evMid.gesture = 6; evMid.progress = 0.6f; evMid.velocity = 1.2f; evMid.movedEnough = YES;
                            [self.springboard fluidGestureProgress:evMid];
                            NSLog(@"[Verify] fluidGestureStart=%d visibility@0.6=%.3f", started, [self.springboard visibility]);
                            [self _saveLayer:root toPNG:[dumpDir stringByAppendingPathComponent:@"05_pinch_mid.png"]];
                            [self.springboard fluidGestureEnd:evMid];
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                NSLog(@"[Verify] post-pinch visible=%d visibility=%.3f", [self.springboard visible], [self.springboard visibility]);
                                [NSApp terminate:nil];
                            });
                        });
                    });
                });
            });
        });
    });
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    (void)application;
    if (urls.count > 0 && [self.springboard respondsToSelector:@selector(importURLs:)]) {
        [self.springboard performSelector:@selector(importURLs:) withObject:urls];
    }
}

#pragma mark - Real Apple Dock Right-Click Menu (Alphabetical Apps & Folders from Launchpad DB)

- (void)_populateDockMenu:(NSMenu *)menu fromContainerChildren:(NSArray *)children {
    // Exact reconstruction of Dock's FUN_10029f800 + FUN_10029f9e6 + FUN_10029f060:
    // walks pages -> LPApp items and LPGroup folders (recursively as submenus),
    // sorted alphabetically with localized case-insensitive numeric comparison!
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    for (id child in children) {
        if ([child isKindOfClass:[LPPage class]]) {
            NSArray *pageKids = [(LPPage *)child children];
            for (id item in pageKids) {
                if ([item isKindOfClass:[LPApp class]]) {
                    LPApp *app = (LPApp *)item;
                    NSString *title = [app title];
                    if (!title.length) continue;
                    NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title
                                                                action:@selector(_dockMenuLaunchApp:)
                                                         keyEquivalent:@""];
                    mi.target = self;
                    mi.representedObject = app;
                    [items addObject:mi];
                } else if ([item isKindOfClass:[LPGroup class]]) {
                    LPGroup *grp = (LPGroup *)item;
                    NSString *title = [grp title] ?: @"";
                    NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
                    NSMenu *sub = [[NSMenu alloc] initWithTitle:title];
                    [self _populateDockMenu:sub fromContainerChildren:[grp children]];
                    if (sub.numberOfItems > 0) {
                        mi.submenu = sub;
                        [items addObject:mi];
                    }
                }
            }
        } else if ([child isKindOfClass:[LPApp class]]) {
            LPApp *app = (LPApp *)child;
            NSString *title = [app title];
            if (!title.length) continue;
            NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title
                                                        action:@selector(_dockMenuLaunchApp:)
                                                 keyEquivalent:@""];
            mi.target = self;
            mi.representedObject = app;
            [items addObject:mi];
        } else if ([child isKindOfClass:[LPGroup class]]) {
            LPGroup *grp = (LPGroup *)child;
            NSString *title = [grp title] ?: @"";
            NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
            NSMenu *sub = [[NSMenu alloc] initWithTitle:title];
            [self _populateDockMenu:sub fromContainerChildren:[grp children]];
            if (sub.numberOfItems > 0) {
                mi.submenu = sub;
                [items addObject:mi];
            }
        }
    }

    [items sortUsingComparator:^NSComparisonResult(NSMenuItem *a, NSMenuItem *b) {
        return [a.title localizedStandardCompare:b.title];
    }];

    for (NSMenuItem *mi in items) {
        [menu addItem:mi];
    }
}

- (void)_dockMenuLaunchApp:(NSMenuItem *)sender {
    LPApp *app = sender.representedObject;
    if (![app isKindOfClass:[LPApp class]]) return;
    [app resolveURLFromBookMark:YES url:^(NSURL *url) {
        if (!url) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [[NSWorkspace sharedWorkspace] openApplicationAtURL:url
                                                  configuration:cfg
                                              completionHandler:^(NSRunningApplication *running, NSError *error) {
                                                  (void)running;
                                                  if (error) {
                                                      dispatch_async(dispatch_get_main_queue(), ^{
                                                          [[NSWorkspace sharedWorkspace] openURL:url];
                                                      });
                                                  }
                                              }];
        });
    }];
}

- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
    (void)sender;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Launchpad"];
    LPGroup *rootGroup = [self.springboard respondsToSelector:@selector(rootGroup)] ? [self.springboard rootGroup] : nil;
    if (rootGroup && [[rootGroup children] count] > 0) {
        [self _populateDockMenu:menu fromContainerChildren:[rootGroup children]];
        [menu addItem:[NSMenuItem separatorItem]];
    }
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:LPLocalized(@"menu.settings", @"Settings…")
                                                          action:@selector(_menuOpenSettings:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [menu addItem:settingsItem];
    return menu;
}

- (BOOL)_relaunchIfBinaryReplacedOnDisk {
    if (!_launchedIdentity.valid || _launchedExecPath.length == 0) return NO;
    struct stat cur;
    if (stat(_launchedExecPath.fileSystemRepresentation, &cur) != 0) return NO;
    BOOL changed = (cur.st_dev != _launchedIdentity.dev ||
                    cur.st_ino != _launchedIdentity.ino ||
                    (long long)cur.st_mtimespec.tv_sec != _launchedIdentity.mtimeSec ||
                    (long long)cur.st_mtimespec.tv_nsec != _launchedIdentity.mtimeNsec);
    if (!changed) return NO;

    NSLog(@"[Launchpad] Executable on disk changed (%@); relaunching updated binary.", _launchedExecPath);
    NSURL *bundleURL = [[NSBundle mainBundle] bundleURL];
    if (bundleURL) {
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        cfg.createsNewApplicationInstance = YES;
        cfg.activates = YES;
        [[NSWorkspace sharedWorkspace] openApplicationAtURL:bundleURL
                                              configuration:cfg
                                          completionHandler:^(__unused NSRunningApplication *app, __unused NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSApp terminate:nil];
            });
        }];
    } else {
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:_launchedExecPath];
        [task launchAndReturnError:nil];
        [NSApp terminate:nil];
    }
    return YES;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag;
    if ([self _relaunchIfBinaryReplacedOnDisk]) return NO;
    [self.springboard toggleForReason:1];
    return NO;
}

- (BOOL)_isSystemAuthApp:(NSRunningApplication *)app {
    NSString *bid = app.bundleIdentifier;
    if (!bid.length) return NO;
    return [bid isEqualToString:@"com.apple.SecurityAgent"] ||
           [bid isEqualToString:@"com.apple.CoreServicesUIAgent"] ||
           [bid isEqualToString:@"com.apple.LocalAuthentication.UIAgent"] ||
           [bid isEqualToString:@"com.apple.authorizationhost"] ||
           [bid isEqualToString:@"com.apple.UserNotificationCenter"];
}

- (void)_dismissLaunchpadIfExternal {
    if (!self.springboard || ![self.springboard visible]) return;
    if ([self.springboard hasActiveDeletionAction]) return;
    if ([self.springboard dragging]) return;
    _lastCmdQTime = 0.0;
    [self.springboard dismissForReason:1];
}

- (void)_workspaceDidActivateApplication:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.processIdentifier == getpid()) return;
    if ([self _isSystemAuthApp:app]) return;
    [self _dismissLaunchpadIfExternal];
}

- (void)_workspaceWillLaunchApplication:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.processIdentifier == getpid()) return;
    if (app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    if ([self _isSystemAuthApp:app]) return;
    [self _dismissLaunchpadIfExternal];
}

- (void)_overlayWindowDidResignKey:(NSNotification *)note {
    (void)note;
    if (!self.springboard || ![self.springboard visible]) return;
    if ([self.springboard hasActiveDeletionAction]) return;
    // Defer one tick so key transfers to our own windows (e.g. _dragWindow during icon drag) settle first.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.springboard || ![self.springboard visible]) return;
        if ([self.springboard hasActiveDeletionAction]) return;
        if ([NSApp keyWindow] != nil) return;
        NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
        if (front && [self _isSystemAuthApp:front]) return;
        [self _dismissLaunchpadIfExternal];
    });
}

- (void)resetCmdQGuard {
    _lastCmdQTime = 0.0;
}

- (void)_menuQuit:(id)sender {
    NSEvent *ev = [NSApp currentEvent];
    BOOL isKeyEvent = (ev && ev.type == NSEventTypeKeyDown);
    if (self.springboard && [self.springboard visible] && isKeyEvent) {
        if (ev.isARepeat) {
            return;
        }
        CFTimeInterval now = CACurrentMediaTime();
        if (_lastCmdQTime > 0.0 && (now - _lastCmdQTime) <= 1.5) {
            _lastCmdQTime = 0.0;
            [NSApp terminate:sender];
            return;
        }
        _lastCmdQTime = now;
        return;
    }
    _lastCmdQTime = 0.0;
    [NSApp terminate:sender];
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    (void)notification;
    if ([self.springboard visible]) {
        NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
        if (![self.springboard hasActiveDeletionAction] && (!front || ![self _isSystemAuthApp:front])) {
            [self _dismissLaunchpadIfExternal];
        }
    } else {
        WALayerKitWindow *win = [self.springboard containerWindow];
        if ([win respondsToSelector:@selector(setMenuBarCoverOpacity:animated:duration:timingFunction:)]) {
            [win setMenuBarCoverOpacity:0.0f animated:NO duration:0.0 timingFunction:nil];
        }
    }
}

- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object == NSApp && [key isEqual:@"effectiveAppearance"]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self.springboard refreshAppearanceIcons]; });
    } else {
        [super observeValueForKeyPath:key ofObject:object change:change context:context];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    if (self.springboard) [NSApp removeObserver:self forKeyPath:@"effectiveAppearance"];
    (void)notification;
    WALayerKitWindow *win = [self.springboard containerWindow];
    if ([win respondsToSelector:@selector(order:otherWindow:)]) {
        [win order:0 otherWindow:0];
    }
    [self.triggers stop];
    [self.springboard invalidate];
    if (_lockFD >= 0) {
        close(_lockFD);
        _lockFD = -1;
    }
}

- (void)_handleToggleNotification:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.springboard toggleForReason:1];
    });
}

- (void)_screenParamsChanged:(NSNotification *)note {
    (void)note;
    CGDirectDisplayID curID = [self.springboard display];
    CGRect curBounds = CGDisplayBounds(curID);
    if (curID != _lastDisplayID || !CGRectEqualToRect(curBounds, _lastDisplayBounds)) {
        _lastDisplayID = curID;
        _lastDisplayBounds = curBounds;
        [self.springboard displayChanged];
    }
}

#pragma mark - Main Menu & Status Bar Item (Left-click = Open Launchpad, Right-click = Context Menu)

- (void)_setupMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *appMenuItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    [mainMenu addItem:appMenuItem];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Launchpad"];
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:LPLocalized(@"menu.settings", @"Settings")
                                                          action:@selector(_menuOpenSettings:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [appMenu addItem:settingsItem];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:LPLocalized(@"menu.quit", @"Quit")
                                                      action:@selector(_menuQuit:)
                                               keyEquivalent:@"q"];
    quitItem.target = self;
    [appMenu addItem:quitItem];
    appMenuItem.submenu = appMenu;

    NSMenuItem *windowMenuItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    [mainMenu addItem:windowMenuItem];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    NSMenuItem *closeItem = [[NSMenuItem alloc] initWithTitle:LPLocalized(@"menu.close", @"Close")
                                                       action:@selector(performClose:)
                                                keyEquivalent:@"w"];
    [windowMenu addItem:closeItem];
    windowMenuItem.submenu = windowMenu;

    NSApp.mainMenu = mainMenu;
}

- (void)_applyShowMenuBarIcon:(BOOL)show {
    if (!show) {
        if (self.statusItem) {
            [[NSStatusBar systemStatusBar] removeStatusItem:self.statusItem];
            self.statusItem = nil;
        }
        return;
    }
    if (!self.statusItem) {
        self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
        self.statusItem.button.target = self;
        self.statusItem.button.action = @selector(_statusItemClicked:);
        [self.statusItem.button sendActionOn:(NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp)];
    }
    self.statusItem.button.image = LPCreateMenuBarIconImage();
}

- (void)_setupStatusItem {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL show = ([ud objectForKey:kLPPrefShowMenuBarIcon] != nil) ? [ud boolForKey:kLPPrefShowMenuBarIcon] : YES;
    [self _applyShowMenuBarIcon:show];
}

- (NSMenu *)_buildContextMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Launchpad"];
    menu.autoenablesItems = NO;

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:LPLocalized(@"menu.settings", @"Settings…")
                                                          action:@selector(_menuOpenSettings:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [menu addItem:settingsItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:LPLocalized(@"menu.quit", @"Quit")
                                                      action:@selector(terminate:)
                                               keyEquivalent:@"q"];
    quitItem.target = NSApp;
    [menu addItem:quitItem];

    return menu;
}

- (void)_statusItemClicked:(NSStatusBarButton *)sender {
    NSEvent *ev = [NSApp currentEvent];
    BOOL isRightClick = (ev.type == NSEventTypeRightMouseUp ||
                         (ev.type == NSEventTypeLeftMouseUp && (ev.modifierFlags & NSEventModifierFlagControl) != 0));
    if (isRightClick) {
        NSMenu *menu = [self _buildContextMenu];
        self.statusItem.menu = menu;
        [sender performClick:nil];
        self.statusItem.menu = nil;
    } else {
        [self.springboard toggleForReason:1];
    }
}

- (void)_menuOpenSettings:(id)sender {
    (void)sender;
    if ([self.springboard visible]) {
        [self.springboard dismissForReason:1];
    }
    if (!self.settingsController) {
        self.settingsController = [[LPSettingsWindowController alloc] initWithTriggers:self.triggers];
        __weak typeof(self) weakSelf = self;
        self.settingsController.onShowMenuBarIconChanged = ^(BOOL show) {
            [weakSelf _applyShowMenuBarIcon:show];
        };
        self.settingsController.onImportLayout = ^NSUInteger(NSArray *rows, NSError **error) {
            NSUInteger count = [LPLayoutTransfer apply:rows database:LPLayoutTransfer.database
                capacity:gSpringboardRows * gSpringboardColumns error:error];
            if (count) [weakSelf.springboard _rebuildStateFromDisk];
            return count;
        };
        self.settingsController.onResetLayout = ^{
            [weakSelf _resetLaunchpadLayout];
        };
        self.settingsController.onClearIconCache = ^{
            [weakSelf.springboard clearIconCache];
        };
    }
    [self.settingsController showSettingsWindow];
}

- (void)_resetLaunchpadLayout {
    NSString *dbDir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                       stringByAppendingPathComponent:@"LaunchpadRevived"];
    NSString *dbPath = [dbDir stringByAppendingPathComponent:@"db"];
    [[NSFileManager defaultManager] removeItemAtPath:dbPath error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[dbPath stringByAppendingString:@"-wal"] error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[dbPath stringByAppendingString:@"-shm"] error:nil];
    [self.springboard _rebuildStateFromDisk];
}

- (void)_dumpWindow:(NSWindow *)win toPNG:(NSString *)path {
    if (!win) return;
    NSView *frameView = win.contentView.superview ?: win.contentView;
    [frameView layoutSubtreeIfNeeded];
    NSRect bounds = frameView.bounds;
    NSBitmapImageRep *rep = [frameView bitmapImageRepForCachingDisplayInRect:bounds];
    if (!rep) return;
    [frameView cacheDisplayInRect:bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [png writeToFile:path atomically:YES];
    NSLog(@"[SettingsVerify] Saved %@ (%ldx%ld)", path.lastPathComponent, (long)rep.pixelsWide, (long)rep.pixelsHigh);
}

- (void)_dumpSettingsUIToDirectory:(NSString *)dumpDir {
    [[NSFileManager defaultManager] createDirectoryAtPath:dumpDir withIntermediateDirectories:YES attributes:nil error:nil];
    [self _menuOpenSettings:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self _dumpWindow:self.settingsController.window toPNG:[dumpDir stringByAppendingPathComponent:@"settings_general.png"]];
        [self.settingsController selectTabIdentifier:@"LPAboutSettingsTab"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self _dumpWindow:self.settingsController.window toPNG:[dumpDir stringByAppendingPathComponent:@"settings_about.png"]];
            LPAccessibilitySheetController *sheet = [[LPAccessibilitySheetController alloc] init];
            [sheet.window center];
            [sheet.window makeKeyAndOrderFront:nil];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self _dumpWindow:sheet.window toPNG:[dumpDir stringByAppendingPathComponent:@"ax_sheet.png"]];
                [NSApp terminate:nil];
            });
        });
    });
}

- (void)_menuCheckForUpdates:(id)sender {
    (void)sender;
    if (!_updateChecker) {
        _updateChecker = [[LPUpdateChecker alloc] init];
    }
    [_updateChecker checkManually:YES];
}

#pragma mark - Legacy Dock-Replacement Launchpad Detection & Uninstaller

- (BOOL)_isLegacyLaunchpadAppStubAtPath:(NSString *)appPath {
    NSString *infoPath = [appPath stringByAppendingPathComponent:@"Contents/Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    if (![info isKindOfClass:[NSDictionary class]]) return NO;
    return [info[@"CFBundleIdentifier"] isEqualToString:@"com.apple.launchpad.launcher"];
}

- (BOOL)_hasLegacyDockReplacementInstall {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *agentPlist = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/com.launchpad.agent.plist"];
    if ([fm fileExistsAtPath:agentPlist]) return YES;
    if ([fm fileExistsAtPath:@"/Users/Shared/.launchpad"]) return YES;
    if ([self _isLegacyLaunchpadAppStubAtPath:@"/Applications/Launchpad.app"]) return YES;
    return NO;
}

- (void)_checkForLegacyInstallationAndShowAfter:(BOOL)showAfter {
    if (![self _hasLegacyDockReplacementInstall]) {
        if (showAfter) [self.springboard showForReason:1];
        return;
    }

    // Make sure the fullscreen overlay window is completely ordered out before presenting the modal alert
    // so it cannot sit at kCGDockWindowLevel - 1 above the NSAlert and intercept mouse clicks.
    if ([self.springboard visible]) {
        [self.springboard dismissForReason:1];
    }
    WALayerKitWindow *win = [self.springboard containerWindow];
    if ([win respondsToSelector:@selector(order:otherWindow:)]) {
        [win order:0 otherWindow:0];
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = LPLocalized(@"legacy.uninstall.title", @"Older Launchpad Installation Detected");
    alert.informativeText = LPLocalized(@"legacy.uninstall.message",
                                        @"An older Dock-replacement installation of Launchpad was found on this Mac. Would you like to uninstall it and restore the default macOS Dock?");
    [alert addButtonWithTitle:LPLocalized(@"legacy.uninstall.action", @"Uninstall")];
    [alert addButtonWithTitle:LPLocalized(@"legacy.uninstall.cancel", @"Not Now")];
    if (@available(macOS 11.0, *)) {
        alert.buttons.firstObject.hasDestructiveAction = YES;
    }

    [NSApp activateIgnoringOtherApps:YES];
    [alert layout];
    [alert.window center];
    [alert.window makeKeyAndOrderFront:nil];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        [self _performLegacyUninstallInteractive:YES];
    }

    if (showAfter) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.springboard showForReason:1];
        });
    }
}

- (void)_runTool:(NSString *)launchPath arguments:(NSArray<NSString *> *)args {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:launchPath];
    task.arguments = args;
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    [task launchAndReturnError:nil];
    [task waitUntilExit];
}

- (BOOL)_performLegacyUninstallInteractive:(BOOL)interactive {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *agentPlist = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/com.launchpad.agent.plist"];
    NSString *sharedDir = @"/Users/Shared/.launchpad";

    // 1. Unload user-session legacy LaunchAgents & restore Apple's default Dock agent
    if ([fm fileExistsAtPath:agentPlist]) {
        [self _runTool:@"/bin/launchctl" arguments:@[@"unload", agentPlist]];
    }
    NSString *legacyDockPlist = [sharedDir stringByAppendingPathComponent:@"com.apple.Dock.plist"];
    if ([fm fileExistsAtPath:legacyDockPlist]) {
        [self _runTool:@"/bin/launchctl" arguments:@[@"unload", legacyDockPlist]];
    }
    for (NSString *extra in @[@"com.apple.controlcenter.plist", @"com.apple.notificationcenterui.plist", @"com.apple.screencaptureui.plist"]) {
        NSString *p = [sharedDir stringByAppendingPathComponent:extra];
        if ([fm fileExistsAtPath:p]) {
            [self _runTool:@"/bin/launchctl" arguments:@[@"unload", p]];
            NSString *sysP = [@"/System/Library/LaunchAgents" stringByAppendingPathComponent:extra];
            if ([fm fileExistsAtPath:sysP]) {
                [self _runTool:@"/bin/launchctl" arguments:@[@"load", sysP]];
            }
        }
    }
    [self _runTool:@"/bin/launchctl" arguments:@[@"load", @"/System/Library/LaunchAgents/com.apple.Dock.plist"]];
    [self _runTool:@"/bin/launchctl" arguments:@[@"start", @"com.apple.Dock.agent"]];

    // 2. Remove legacy files directly first; collect any paths that require admin privileges
    NSMutableArray<NSString *> *needsAdminPaths = [NSMutableArray array];
    if ([fm fileExistsAtPath:agentPlist]) {
        if (![fm removeItemAtPath:agentPlist error:nil]) {
            [needsAdminPaths addObject:agentPlist];
        }
    }
    if ([fm fileExistsAtPath:sharedDir]) {
        if (![fm removeItemAtPath:sharedDir error:nil]) {
            [needsAdminPaths addObject:sharedDir];
        }
    }
    // Only remove /Applications/Launchpad.app if it is the legacy Apple stub (com.apple.launchpad.launcher),
    // NEVER our own standalone com.mac.launchpad app!
    NSString *oldAppPath = @"/Applications/Launchpad.app";
    if ([self _isLegacyLaunchpadAppStubAtPath:oldAppPath]) {
        if (![fm removeItemAtPath:oldAppPath error:nil]) {
            [needsAdminPaths addObject:oldAppPath];
        }
    }

    // 3. If any legacy files require admin privileges, prompt natively via AppleScript/Authorization
    BOOL failed = NO;
    if (needsAdminPaths.count > 0) {
        NSMutableString *rmCmd = [NSMutableString stringWithString:@"/bin/rm -rf"];
        for (NSString *p in needsAdminPaths) {
            NSString *escaped = [p stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
            [rmCmd appendFormat:@" '%@'", escaped];
        }
        NSString *asEscaped = [[rmCmd stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
                               stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        NSString *script = [NSString stringWithFormat:@"do shell script \"%@\" with administrator privileges", asEscaped];
        NSTask *authTask = [[NSTask alloc] init];
        authTask.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
        authTask.arguments = @[@"-e", script];
        authTask.standardOutput = [NSFileHandle fileHandleWithNullDevice];
        authTask.standardError = [NSFileHandle fileHandleWithNullDevice];
        [authTask launchAndReturnError:nil];
        [authTask waitUntilExit];
        if (authTask.terminationStatus != 0) {
            failed = YES;
        }
    }

    BOOL success = (!failed && ![self _hasLegacyDockReplacementInstall]);
    if (interactive) {
        NSAlert *done = [[NSAlert alloc] init];
        if (success) {
            done.alertStyle = NSAlertStyleInformational;
            done.messageText = LPLocalized(@"legacy.uninstall.done.title", @"Older Installation Removed");
            done.informativeText = LPLocalized(@"legacy.uninstall.done.message", @"The older Launchpad installation has been removed and the default macOS Dock has been restored.");
        } else {
            done.alertStyle = NSAlertStyleWarning;
            done.messageText = LPLocalized(@"legacy.uninstall.failed.title", @"Could Not Finish Uninstalling");
            done.informativeText = LPLocalized(@"legacy.uninstall.failed.message", @"Administrator permission is required to remove the remaining legacy files.");
        }
        [done addButtonWithTitle:LPLocalized(@"common.ok", @"OK")];
        [done runModal];
    }
    return success;
}

@end
