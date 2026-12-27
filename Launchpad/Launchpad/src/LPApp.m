/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#import "LaunchpadMaster.h"
#import <dlfcn.h>
#import <objc/message.h>

@interface _LPAppLSApplicationRecord : NSObject
- (instancetype)initWithURL:(NSURL *)url allowPlaceholder:(BOOL)allowPlaceholder error:(NSError **)error;
- (BOOL)isWebApp;
@end

static id LPAppRenderWideBitmap(size_t size, void (^drawBlock)(CGContextRef ctx)) {
    if (size == 0 || !drawBlock) {
        return nil;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedDisplayP3);
    size_t bpc = 16;
    CGBitmapInfo bitmapInfo = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Host);
    size_t bpr = ((size * 8) + 15) & ~(size_t)15;
    if (!cs) {
        cs = CGColorSpaceCreateDeviceRGB();
        bpc = 8;
        bitmapInfo = kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host;
        bpr = ((size * 4) + 63) & ~(size_t)63;
    }
    CGContextRef ctx = CGBitmapContextCreate(NULL, size, size, bpc, bpr, cs, bitmapInfo);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        return nil;
    }
    drawBlock(ctx);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return CFBridgingRelease(img);
}

static id LPAppLoadIconWithBinding(CFTypeRef binding, NSURL *url, unsigned long long size) {
    if (size == 0) {
        return nil;
    }
    typedef CGImageRef (*ISCreateCGImageFn)(CFTypeRef binding, CGSize size, uint32_t scale, CFDictionaryRef options);
    static ISCreateCGImageFn sISCreateCGImage = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sISCreateCGImage = (ISCreateCGImageFn)dlsym(RTLD_DEFAULT, "ISCreateCGImageFromBindingWithSizeScaleAndOptions");
    });

    return LPAppRenderWideBitmap((size_t)size, ^(CGContextRef ctx) {
        CGContextSaveGState(ctx);
        CGContextSetBlendMode(ctx, kCGBlendModeCopy);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGImageRef cgImg = NULL;
        if (binding && sISCreateCGImage) {
            cgImg = sISCreateCGImage(binding, CGSizeMake((CGFloat)size, (CGFloat)size), 1, NULL);
        }
        if (!cgImg && url) {
            NSString *path = [url path];
            if (path) {
                NSImage *nsImg = [[NSWorkspace sharedWorkspace] iconForFile:path];
                if (nsImg) {
                    NSRect rect = NSMakeRect(0, 0, (CGFloat)size, (CGFloat)size);
                    cgImg = [nsImg CGImageForProposedRect:&rect context:nil hints:nil];
                    if (cgImg) {
                        CGImageRetain(cgImg);
                    }
                }
            }
        }
        if (cgImg) {
            CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)size, (CGFloat)size), cgImg);
            CFRelease(cgImg);
        } else {
            if (os_log_type_enabled(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR)) {
                os_log_error(OS_LOG_DEFAULT, "LPApp: icon generation failed for %@", url);
            }
        }
        CGContextRestoreGState(ctx);
        CGContextFlush(ctx);
    });
}

static NSString *LPAppResolveCFStringSymbol(const char *symbolName) {
    CFStringRef *sym = (CFStringRef *)dlsym(RTLD_DEFAULT, symbolName);
    if (sym && *sym) {
        return (__bridge NSString *)(*sym);
    }
    return nil;
}

static NSData *LPAppCreateBookmarkData(NSURL *url) {
    if (!url) {
        return nil;
    }
    return [url bookmarkDataWithOptions:0x20000200ULL
         includingResourceValuesForKeys:nil
                          relativeToURL:nil
                                  error:nil];
}

static id LPAppCreateLiveCalendarCGImage(size_t size, BOOL dark) {
    if (size == 0) return nil;
    static Class sCUIKIconClass = Nil;
    static Class sISImageDescriptorClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/CalendarUIKit.framework/CalendarUIKit", RTLD_NOW);
        sCUIKIconClass = NSClassFromString(@"CUIKIcon");
        sISImageDescriptorClass = NSClassFromString(@"ISImageDescriptor");
    });
    if (!sCUIKIconClass || !sISImageDescriptorClass) return nil;

    SEL initIconSel = sel_registerName("initWithDate:calendar:format:");
    SEL initDescSel = sel_registerName("initWithSize:scale:");
    SEL prepImgSel = sel_registerName("prepareImageForDescriptor:");
    SEL imgForImageDescSel = sel_registerName("imageForImageDescriptor:");
    SEL imgForDescSel = sel_registerName("imageForDescriptor:");
    SEL cgImgSel = sel_registerName("CGImage");
    if (![sCUIKIconClass instancesRespondToSelector:initIconSel] ||
        ![sISImageDescriptorClass instancesRespondToSelector:initDescSel]) {
        return nil;
    }

    typedef id (*InitCUIKIconFn)(id, SEL, NSDate *, NSCalendar *, NSInteger);
    typedef id (*InitISDescFn)(id, SEL, CGSize, CGFloat);
    typedef void (*PrepForDescFn)(id, SEL, id);
    typedef id (*ImgForDescFn)(id, SEL, id);
    typedef CGImageRef (*CGImageGetterFn)(id, SEL);

    id rawIcon = [sCUIKIconClass alloc];
    id icon = ((InitCUIKIconFn)objc_msgSend)(rawIcon, initIconSel, [NSDate date], [NSCalendar currentCalendar], 0);
    if (!icon) return nil;

    // Render at 2x if size is even so IconServices picks crisp Retina typography, then draw into exact size x size bitmap
    CGFloat logicalSize = (size >= 64) ? ((CGFloat)size / 2.0) : (CGFloat)size;
    CGFloat scale = (size >= 64) ? 2.0 : 1.0;
    id rawDesc = [sISImageDescriptorClass alloc];
    id desc = ((InitISDescFn)objc_msgSend)(rawDesc, initDescSel, CGSizeMake(logicalSize, logicalSize), scale);
    if (!desc) return nil;
    if (dark && [desc respondsToSelector:@selector(setAppearance:)])
        ((void (*)(id,SEL,NSInteger))objc_msgSend)(desc,@selector(setAppearance:),1);

    id isImg = nil;
    if ([icon respondsToSelector:imgForImageDescSel]) {
        isImg = ((ImgForDescFn)objc_msgSend)(icon, imgForImageDescSel, desc);
    } else if ([icon respondsToSelector:imgForDescSel]) {
        if ([icon respondsToSelector:prepImgSel]) {
            ((PrepForDescFn)objc_msgSend)(icon, prepImgSel, desc);
        }
        isImg = ((ImgForDescFn)objc_msgSend)(icon, imgForDescSel, desc);
    }
    if (!isImg || ![isImg respondsToSelector:cgImgSel]) return nil;

    CGImageRef cgImg = ((CGImageGetterFn)objc_msgSend)(isImg, cgImgSel);
    if (!cgImg) return nil;
    CGImageRetain(cgImg);

    id result = LPAppRenderWideBitmap(size, ^(CGContextRef ctx) {
        CGContextSaveGState(ctx);
        CGContextSetBlendMode(ctx, kCGBlendModeCopy);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)size, (CGFloat)size), cgImg);
        CGContextRestoreGState(ctx);
        CGContextFlush(ctx);
    });
    CGImageRelease(cgImg);
    return result;
}

id LPAppCopyLiveCalendarIconForSize(size_t size) {
    return LPAppCreateLiveCalendarCGImage(size,NO);
}

static int LPAppUninstallabilityOfURL(NSURL *url) {
    if (!url) {
        return 0;
    }
    NSString *path = [url path];
    if (!path || [path hasPrefix:@"/System/"]) {
        return 0;
    }
    // Use Apple's real Uninstall.framework UNUninstallClient (exact match for Dock's
    // SystemApplicationUninstaller::uninstallabilityOfFileAtURL:, which recognizes
    // App Store apps, wrapped iOS apps, and Safari Web Apps!)
    static id sUninstallClient = nil;
    static SEL sCheckSel = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/Uninstall.framework/Uninstall", RTLD_NOW);
        Class clientCls = NSClassFromString(@"UNUninstallClient");
        SEL initSel = sel_registerName("initWithDelegate:");
        sCheckSel = sel_registerName("uninstallablityOfFileAtURL:");
        if (clientCls && [clientCls instancesRespondToSelector:initSel] &&
            [clientCls instancesRespondToSelector:sCheckSel]) {
            typedef id (*InitFn)(id, SEL, id);
            sUninstallClient = ((InitFn)objc_msgSend)([clientCls alloc], initSel, nil);
        }
    });
    if (sUninstallClient && sCheckSel) {
        typedef int (*CheckFn)(id, SEL, NSURL *);
        int status = ((CheckFn)objc_msgSend)(sUninstallClient, sCheckSel, url);
        if (status == 1) {
            return 1;
        }
    }
    NSString *receipt = [path stringByAppendingPathComponent:@"Contents/_MASReceipt/receipt"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:receipt]) {
        return 1;
    }
    return 0;
}

// Use the system's dark rendition when available. These images are for
// display only: the layout database keeps its original, appearance-neutral cache.
@protocol LPSystemIcon <NSObject>
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithSize:(CGSize)size scale:(CGFloat)scale;
@end

static id LPDarkImage(NSURL *url, NSUInteger size) {
    Class iconClass = NSClassFromString(@"ISIcon");
    Class descriptorClass = NSClassFromString(@"ISImageDescriptor");
    id<LPSystemIcon> raw = [iconClass alloc];
    if (!size || ![raw respondsToSelector:@selector(initWithURL:)] ||
        ![descriptorClass instancesRespondToSelector:@selector(initWithSize:scale:)]) return nil;
    id icon = [raw initWithURL:url];
    CGFloat scale = size >= 64 ? 2 : 1;
    id desc = [(id<LPSystemIcon>)[descriptorClass alloc] initWithSize:CGSizeMake(size/scale,size/scale) scale:scale];
    if (![desc respondsToSelector:@selector(setAppearance:)] ||
        ![icon respondsToSelector:@selector(prepareImageForDescriptor:)] ||
        ![icon respondsToSelector:@selector(imageForDescriptor:)]) return nil;
    ((void (*)(id,SEL,NSInteger))objc_msgSend)(desc,@selector(setAppearance:),1);
    ((void (*)(id,SEL,id))objc_msgSend)(icon,@selector(prepareImageForDescriptor:),desc);
    id image = ((id (*)(id,SEL,id))objc_msgSend)(icon,@selector(imageForDescriptor:),desc);
    if (![image respondsToSelector:@selector(CGImage)]) return nil;
    if ([image respondsToSelector:@selector(placeholder)] &&
        ((BOOL (*)(id,SEL))objc_msgSend)(image,@selector(placeholder))) return nil;
    CGImageRef cg = ((CGImageRef (*)(id,SEL))objc_msgSend)(image,@selector(CGImage));
    return cg ? CFBridgingRelease(CGImageRetain(cg)) : nil;
}

@implementation LPApp {
    id _darkIcon, _darkMini;
    NSUInteger _darkSize, _darkMiniSize, _appearanceGeneration;
    BOOL _usesDarkIcons;
}

- (id)icon { return _usesDarkIcons && _darkIcon ? _darkIcon : [super icon]; }
- (id)miniIcon { return _usesDarkIcons && _darkMini ? _darkMini : [super miniIcon]; }

- (void)refreshAppearanceIcons {
    if (!NSThread.isMainThread) return;
    NSString *name = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]];
    BOOL dark = [name isEqual:NSAppearanceNameDarkAqua];
    NSUInteger large = _largeIconSize, mini = _miniIconSize;
    if (_usesDarkIcons == dark && (!dark || (_darkSize == large && _darkMiniSize == mini))) return;
    NSUInteger token = ++_appearanceGeneration;
    if (!dark) {
        [self willChangeValueForKey:@"icon"];
        [self willChangeValueForKey:@"miniIcon"];
        _usesDarkIcons = NO;
        _darkIcon = _darkMini = nil;
        [self didChangeValueForKey:@"miniIcon"];
        [self didChangeValueForKey:@"icon"];
        return;
    }
    NSURL *url = self.lastURL;
    if (!url || !large) return;
    _usesDarkIcons = YES;
    _darkSize = large;
    _darkMiniSize = mini;
    BOOL calendar = [[[self bundleIdentifier] lowercaseString] isEqual:@"com.apple.ical"];
    static NSOperationQueue *queue;
    if (!queue) {
        queue = [NSOperationQueue new];
        queue.maxConcurrentOperationCount = 4;
        queue.qualityOfService = NSQualityOfServiceUserInitiated;
    }
    [queue addOperationWithBlock:^{
        id full = calendar ? LPAppCreateLiveCalendarCGImage(large,YES) : LPDarkImage(url,large);
        id small = calendar ? LPAppCreateLiveCalendarCGImage(mini,YES) : LPDarkImage(url,mini);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != self->_appearanceGeneration) return;
            [self willChangeValueForKey:@"icon"];
            [self willChangeValueForKey:@"miniIcon"];
            self->_darkIcon = full;
            self->_darkMini = small;
            [self didChangeValueForKey:@"miniIcon"];
            [self didChangeValueForKey:@"icon"];
        });
    }];
}

- (void)retrieveImageOfLargeSize:(unsigned long long)large andMiniSize:(unsigned long long)mini {
    [super retrieveImageOfLargeSize:large andMiniSize:mini];
    [self refreshAppearanceIcons];
}

- (void)setCustomIcon:(id)icon {
    [super setCustomIcon:icon];
    if (_usesDarkIcons && [[[self bundleIdentifier] lowercaseString] isEqual:@"com.apple.ical"]) {
        _darkSize = 0;
        [self refreshAppearanceIcons];
    }
}

- (id)initWithSQLStatement:(sqlite3_stmt *)stmt withColumn:(int *)col {
    self = [super initWithSQLStatement:stmt withColumn:col];
    if (self) {
        const unsigned char *bundleIDText = sqlite3_column_text(stmt, (*col)++);
        if (bundleIDText) {
            _bundleID = [[NSString alloc] initWithUTF8String:(const char *)bundleIDText];
        }

        NSString *lowerBundleID = [_bundleID lowercaseString];
        NSArray<NSArray<NSString *> *> *migrations = @[
            @[@"com.apple.ical", @"/Applications/iCal.app", @"/System/Applications/Calendar.app"],
            @[@"com.apple.addressbook", @"/Applications/Address Book.app", @"/System/Applications/Contacts.app"],
            @[@"com.apple.ichat", @"/Applications/iChat.app", @"/System/Applications/Messages.app"],
            @[@"com.apple.ibooksx", @"/Applications/iBooks.app", @"/System/Applications/Books.app"],
            @[@"com.apple.keychainaccess", @"/Applications/Utilities/Keychain Access.app", @"/System/Library/CoreServices/Applications/Keychain Access.app"],
        ];
        for (NSArray<NSString *> *entry in migrations) {
            if ([lowerBundleID isEqualToString:entry[0]]) {
                if ([[_lastURL path] isEqualToString:entry[1]]) {
                    _lastURL = [NSURL fileURLWithPath:entry[2]];
                    _hasMigratedLastURL = 1;
                }
            }
        }
    }
    return self;
}

- (long long)storageType {
    return 4;
}

- (id)storageColumnForProperty:(id)property {
    static NSDictionary *sColumnMap = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColumnMap = @{
            @"bundleIdentifier": @"bundleid",
            @"storeID": @"storeid",
            @"modificationTime": @"moddate",
            @"_bookmarkData": @"bookmark",
        };
    });
    id mapped = sColumnMap[property];
    if (mapped) {
        return mapped;
    }
    return [super storageColumnForProperty:property];
}

- (id)storageCreationProperties {
    static NSArray *sProps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sProps = @[@"title", @"bundleIdentifier", @"storeID", @"modificationTime", @"_bookmarkData"];
    });
    return sProps;
}

- (id)storageTable {
    return @"apps";
}

- (void)insertIntoStorage:(id)storage parent:(id)parent withOrder:(long long)order {
    [super insertIntoStorage:storage parent:parent withOrder:order];
    [storage _updateImageStorageForItem:self];
    [storage _updateCategoryStorageForItem:self withCategory:[self categoryUTI]];
}

- (id)initWithURL:(id)url forScan:(unsigned int)scan {
    self = [super initWithURL:url forScan:scan];
    if (self) {
        if (![self _collectApplicationInfoForURL:url]) {
            return nil;
        }
    }
    return self;
}

- (id)snapshotForStorage:(BOOL)forStorage deepCopy:(BOOL)deepCopy {
    return [super snapshotForStorage:forStorage deepCopy:deepCopy];
}

- (BOOL)isApp {
    return YES;
}

- (BOOL)resolvesBookmarks {
    return YES;
}

- (BOOL)hasExtraPlugin {
    return (([self flags] >> 7) & 1) != 0;
}

- (BOOL)uiElement {
    return (([self flags] & 8) >> 3) != 0;
}

- (id)debugDescription {
    NSMutableString *str = [NSMutableString string];
    [str appendString:[self title] ?: @""];
    [str appendString:@"\t\t\t("];
    [str appendFormat:@"%@, ", [self bundleIdentifier]];
    [str appendFormat:@"%@, ", [self category]];
    [str appendFormat:@"%@", [[self lastURL] path]];
    [str appendString:@")"];
    return str;
}

- (void)updateInfoFromRunnable:(id)other {
    if ([other isKindOfClass:[LPApp class]]) {
        BOOL hadExtraPlugin = [self hasExtraPlugin];
        [super updateInfoFromRunnable:other];
        BOOL hasExtraPluginNow = [self hasExtraPlugin];
        if (hadExtraPlugin != hasExtraPluginNow) {
            [[NSNotificationCenter defaultCenter] postNotificationName:LPAppDockPluginChangedNotification
                                                                object:self];
        }
        if ([gNotificationCenterBadges respondsToSelector:@selector(tellNCAboutUpdatedApp:)]) {
            [gNotificationCenterBadges performSelector:@selector(tellNCAboutUpdatedApp:)
                                            withObject:[other bundleIdentifier]];
        }
    }
}

- (void)loadImagesFromURL:(id)url mini:(unsigned long long)miniSize large:(unsigned long long)largeSize images:(id)block {
    void (^imagesBlock)(id, id) = block;

    // Live Calendar.app icon via macOS CalendarUIKit (CUIKIcon), matching Dock!
    NSString *bid = [[self bundleIdentifier] lowercaseString];
    NSString *path = [url path];
    if ([bid isEqualToString:@"com.apple.ical"] || [path isEqualToString:@"/System/Applications/Calendar.app"]) {
        id liveLarge = LPAppCreateLiveCalendarCGImage((size_t)largeSize,NO);
        id liveMini = LPAppCreateLiveCalendarCGImage((size_t)miniSize,NO);
        if (liveLarge || liveMini) {
            if (imagesBlock) {
                imagesBlock(liveLarge, liveMini);
            }
            return;
        }
    }

    typedef CFTypeRef (*LSBindingCreateWithURLFn)(CFAllocatorRef alloc, CFURLRef url);
    static LSBindingCreateWithURLFn sLSBindingCreateWithURL = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sLSBindingCreateWithURL = (LSBindingCreateWithURLFn)dlsym(RTLD_DEFAULT, "_LSBindingCreateWithURL");
    });

    CFTypeRef binding = NULL;
    if (sLSBindingCreateWithURL && url) {
        binding = sLSBindingCreateWithURL(kCFAllocatorDefault, (__bridge CFURLRef)url);
    }
    id largeImg = nil;
    id miniImg = nil;
    if (binding || url) {
        largeImg = LPAppLoadIconWithBinding(binding, url, largeSize);
        miniImg = LPAppLoadIconWithBinding(binding, url, miniSize);
    }
    if (imagesBlock) {
        imagesBlock(largeImg, miniImg);
    }
    if (binding) {
        CFRelease(binding);
    }
}

- (void)_updateFlags:(unsigned long long *)flagsOut forUninstalabilityAtURL:(id)url {
    unsigned long long flags = *flagsOut;
    NSString *receiptPath = [[url path] stringByAppendingPathComponent:@"Contents/_MASReceipt/receipt"];
    BOOL hasReceipt = [[NSFileManager defaultManager] fileExistsAtPath:receiptPath];
    int uninstallability = LPAppUninstallabilityOfURL(url);
    if (uninstallability == 1) {
        *flagsOut = (flags & ~1ULL) | (hasReceipt ? 1ULL : 0ULL) | 4ULL;
    } else {
        *flagsOut = (flags & ~5ULL) | (hasReceipt ? 1ULL : 0ULL);
    }
}

- (void)_updateFlagsForURL:(id)url andBundleInfo:(id)bundleInfo {
    unsigned long long flags = [self flags];
    [self _updateFlags:&flags forUninstalabilityAtURL:url];

    NSDictionary *info = bundleInfo;
    if (!info && url) {
        info = CFBridgingRelease(CFBundleCopyInfoDictionaryForURL((__bridge CFURLRef)url));
    }

    BOOL (^boolForKey)(NSString *) = ^BOOL(NSString *key) {
        id val = info[key];
        if (val && [val respondsToSelector:@selector(boolValue)]) {
            return [val boolValue];
        }
        return NO;
    };

    if (boolForKey(@"NSBGOnly") || boolForKey(@"LSBackgroundOnly") ||
        boolForKey(@"LSUIElement") || boolForKey(@"NSUIElement")) {
        flags |= 8ULL;
    } else {
        flags &= ~8ULL;
    }

    NSString *dockTilePlugin = LPDictObjectOfClass(info, @"NSDockTilePlugIn", [NSString class]);
    if ([dockTilePlugin length] != 0 && !boolForKey(@"NSDockTilePlugInMenuOnly")) {
        flags |= 0x80ULL;
    } else {
        flags &= ~0x80ULL;
    }

    [self setFlags:flags];
}

- (BOOL)_collectApplicationInfoForURL:(id)urlObj {
    static NSArray *sAppDetailKeys = nil;
    static NSArray *sBasicKeys = nil;
    static NSString *sAppHasSupportedFormatKey = nil;
    static NSString *sAppCategoriesKey = nil;
    static NSString *sAppIsBetaKey = nil;
    static NSString *sBundleIconFileKey = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sAppHasSupportedFormatKey = LPAppResolveCFStringSymbol("_kCFURLApplicationHasSupportedFormatKey");
        sAppCategoriesKey = LPAppResolveCFStringSymbol("_kCFURLApplicationCategoriesKey");
        sAppIsBetaKey = LPAppResolveCFStringSymbol("_kCFURLApplicationIsBetaKey");
        sBundleIconFileKey = LPAppResolveCFStringSymbol("_kCFBundleIconFileKey") ?: @"CFBundleIconFile";

        NSMutableArray *detailKeys = [NSMutableArray arrayWithObject:NSURLContentModificationDateKey];
        if (sAppCategoriesKey) [detailKeys addObject:sAppCategoriesKey];
        if (sAppIsBetaKey) [detailKeys addObject:sAppIsBetaKey];
        sAppDetailKeys = [detailKeys copy];

        sBasicKeys = @[NSURLLocalizedNameKey, NSURLIsSymbolicLinkKey, NSURLIsAliasFileKey];
    });

    NSURL *origURL = urlObj;
    NSString *pathStr = [origURL path];
    NSDictionary *basicValues = [origURL resourceValuesForKeys:sBasicKeys error:nil];

    os_log_t log = LPLogSpringboard();
    if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
        os_log(log, "%@: Collecting app info", pathStr);
    }

    BOOL isAlias = [basicValues[NSURLIsAliasFileKey] boolValue];
    BOOL isSymlink = [basicValues[NSURLIsSymbolicLinkKey] boolValue];

    NSURL *resolvedURL = origURL;
    if (isSymlink) {
        resolvedURL = [origURL URLByResolvingSymlinksInPath];
    } else if (isAlias) {
        NSData *aliasBookmark = [NSURL bookmarkDataWithContentsOfURL:origURL error:nil];
        if (aliasBookmark) {
            NSURL *targetURL = [NSURL URLByResolvingBookmarkData:aliasBookmark
                                                         options:0x10100ULL
                                                   relativeToURL:nil
                                             bookmarkDataIsStale:NULL
                                                           error:nil];
            if (targetURL) {
                resolvedURL = targetURL;
            }
        }
    }

    NSDictionary *infoDict = CFBridgingRelease(CFBundleCopyInfoDictionaryForURL((__bridge CFURLRef)resolvedURL));
    if ([infoDict count] == 0) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Invalid Info.plist", pathStr);
        }
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: App identification failed.", pathStr);
        }
        return NO;
    }

    _bundleID = LPDictObjectOfClass(infoDict, (__bridge NSString *)kCFBundleIdentifierKey, [NSString class]);
    _lastKnownVersion = [self versionFromInfoDictionary:infoDict];

    if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
        os_log(log, "%@: CFBundleIdentifier = %@", pathStr, _bundleID);
    }

    NSArray *appCheckKeys = sAppHasSupportedFormatKey
        ? @[NSURLIsApplicationKey, sAppHasSupportedFormatKey]
        : @[NSURLIsApplicationKey];
    NSDictionary *appCheckValues = [resolvedURL resourceValuesForKeys:appCheckKeys error:nil];
    if (!appCheckValues) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Unable to copy item info", pathStr);
            os_log_error(log, "%@: App identification failed.", pathStr);
        }
        return NO;
    }

    if (![appCheckValues[NSURLIsApplicationKey] boolValue]) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Not a valid application", pathStr);
            os_log_error(log, "%@: App identification failed.", pathStr);
        }
        return NO;
    }

    if (sAppHasSupportedFormatKey && ![appCheckValues[sAppHasSupportedFormatKey] boolValue]) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Cannot run this app on this machine", pathStr);
            os_log_error(log, "%@: App identification failed.", pathStr);
        }
        return NO;
    }

    NSString *localizedName = basicValues[NSURLLocalizedNameKey];
    if ([[localizedName pathExtension] isEqualToString:@"app"]) {
        localizedName = [localizedName stringByDeletingPathExtension];
    }
    _title = [localizedName copy];

    if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
        os_log(log, "%@: Name = %@", pathStr, _title);
    }

    if (!_title) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Invalid name.", pathStr);
            os_log_error(log, "%@: App identification failed.", pathStr);
        }
        return NO;
    }

    if ([_bundleID length] == 0) {
        _bundleID = LPDictObjectOfClass(infoDict, (__bridge NSString *)kCFBundleNameKey, [NSString class]);
        if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
            os_log(log, "%@: No CFBundleIdentifier. Using CFBundleName instead %@", pathStr, _bundleID);
        }
        if ([_bundleID length] == 0) {
            if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
                os_log(log, "%@: No CFBundleName. Using app name.", pathStr);
            }
            _bundleID = [_title copy];
            NSString *execName = LPDictObjectOfClass(infoDict, (__bridge NSString *)kCFBundleExecutableKey, [NSString class]);
            NSString *iconFile = LPDictObjectOfClass(infoDict, sBundleIconFileKey, [NSString class]);
            if ([execName isEqualToString:@"run.sh"] && [iconFile isEqualToString:@"shortcut.icns"]) {
                _categoryUTI = @"public.app-category.games";
            }
        }
        if ([_bundleID length] == 0) {
            _bundleID = nil;
            if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
                os_log_error(log, "%@: No possible bundle name, rejecting.", pathStr);
                os_log_error(log, "%@: App identification failed.", pathStr);
            }
            return NO;
        }
    }

    NSDictionary *detailValues = [resolvedURL resourceValuesForKeys:sAppDetailKeys error:nil];
    NSArray *categories = sAppCategoriesKey ? detailValues[sAppCategoriesKey] : nil;
    if (!categories) {
        NSString *plistCat = LPDictObjectOfClass(infoDict, @"LSApplicationCategoryType", [NSString class]);
        if (plistCat) {
            categories = @[plistCat];
        }
    }
    BOOL isBeta = sAppIsBetaKey ? [detailValues[sAppIsBetaKey] boolValue] : NO;

    if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
        os_log(log, "%@: Categories = %@", pathStr, categories);
    }

    if ([categories count] != 0) {
        _categoryUTI = LPInternString(categories[0]);
    }

    NSDate *modDate = detailValues[NSURLContentModificationDateKey];
    if (modDate) {
        _modificationTime = [modDate timeIntervalSinceReferenceDate];
    }

    _bookmarkData = LPAppCreateBookmarkData(origURL);
    if (!_bookmarkData) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Creating bookmark data failed.", pathStr);
            os_log_error(log, "%@: App identification failed.", pathStr);
        }
        return NO;
    }

    _lastURL = [origURL copy];
    _hasMigratedLastURL = 0;

    [self _updateFlagsForURL:resolvedURL andBundleInfo:infoDict];
    if (isSymlink) {
        [self setFlags:[self flags] | 0x10ULL];
    }
    if (isAlias) {
        [self setFlags:[self flags] | 0x20ULL];
    }

    unsigned long long curFlags = [self flags];
    if (isBeta) {
        [self setFlags:curFlags | 0x800ULL];
    } else if ((curFlags & 1ULL) == 0) {
        Class lsAppRecordClass = NSClassFromString(@"LSApplicationRecord");
        if (lsAppRecordClass) {
            NSError *recErr = nil;
            _LPAppLSApplicationRecord *record = [((_LPAppLSApplicationRecord *)[lsAppRecordClass alloc]) initWithURL:origURL allowPlaceholder:NO error:&recErr];
            if (recErr) {
                if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
                    os_log_error(log, "isWebApp: %@ failed to obtain application record: %{public}@", self, recErr);
                }
            }
            BOOL isWebApp = [record respondsToSelector:@selector(isWebApp)] && [record isWebApp];
            BOOL isShortcutDroplet = [_bundleID hasPrefix:@"com.apple.shortcuts.droplet"];
            if (isWebApp) {
                [self setFlags:[self flags] | 0x1000ULL];
            }
            if (isShortcutDroplet) {
                [self setFlags:[self flags] | 0x2000ULL];
            }
        }
    }

    if ([self uiElement]) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
            os_log(log, "%@: Is UIElement", pathStr);
        }
    }
    if ([self isStoreApp]) {
        if (os_log_type_enabled(log, OS_LOG_TYPE_ERROR)) {
            os_log_error(log, "%@: Is App Store App", pathStr);
        }
    }

    if (os_log_type_enabled(log, OS_LOG_TYPE_DEFAULT)) {
        os_log(log, "%@: App identification a success.", pathStr);
    }
    return YES;
}

@end
