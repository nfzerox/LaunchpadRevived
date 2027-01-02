/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#import "LaunchpadMaster.h"
#import <objc/runtime.h>
#import "VLPInput.h"

@interface _ECTextInputLocalState : NSObject
@property (nonatomic, strong) VLPInput *ime;
@property (nonatomic, strong) NSTextInputContext *context;
@property (nonatomic, strong) CATextLayer *textLayer;
@property (nonatomic, strong) CALayer *selectionLayer;
@property (nonatomic, strong) CALayer *caretLayer;
@property (nonatomic, assign) NSUInteger caretIndex;
@property (nonatomic, assign) NSUInteger dragAnchorIndex;
@property (nonatomic, assign) NSRange selectionRange;
@property (nonatomic, assign) BOOL caretVisible;
@property (nonatomic, assign) NSUInteger activationGeneration;
@property (nonatomic, strong) dispatch_source_t blinkTimer;
@end

@implementation _ECTextInputLocalState
- (void)stopBlinkTimer {
    if (_blinkTimer) {
        dispatch_source_cancel(_blinkTimer);
        _blinkTimer = nil;
    }
}
- (void)dealloc {
    [self stopBlinkTimer];
}
@end

static NSHashTable *sECTextInputLayers = nil;
static char kECTextInputLocalStateKey;

@interface CALayer (ECTextInputHostCompat)
@property (nonatomic, assign) BOOL allowsHitTesting;
- (unsigned int)contextId;
- (void)setContextId:(unsigned int)cid;
@end

@implementation ECTextInputLayer

- (_ECTextInputLocalState *)_localState {
    _ECTextInputLocalState *st = objc_getAssociatedObject(self, &kECTextInputLocalStateKey);
    if (!st) {
        st = [[_ECTextInputLocalState alloc] init];
        st.caretIndex = 0;
        st.selectionRange = NSMakeRange(0, 0);
        st.caretVisible = YES;
        objc_setAssociatedObject(self, &kECTextInputLocalStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

- (void)_setupLocalEditorLayers {
    _ECTextInputLocalState *st = [self _localState];
    if (st.textLayer) {
        return;
    }

    NSDictionary *noAnimActions = @{
        @"contents": [NSNull null],
        @"string": [NSNull null],
        @"bounds": [NSNull null],
        @"position": [NSNull null],
        @"frame": [NSNull null],
        @"hidden": [NSNull null],
        @"opacity": [NSNull null],
        @"foregroundColor": [NSNull null],
        @"backgroundColor": [NSNull null],
        @"sublayers": [NSNull null]
    };

    CALayer *host = (CALayer *)_hostLayer;
    host.masksToBounds = YES;
    host.actions = noAnimActions;

    CALayer *selectionLayer = [CALayer new];
    selectionLayer.allowsHitTesting = NO;
    selectionLayer.actions = noAnimActions;
    CGColorRef selColor = CGColorCreateGenericRGB(0.22, 0.56, 1.0, 0.55);
    selectionLayer.backgroundColor = selColor;
    CGColorRelease(selColor);
    selectionLayer.cornerRadius = 2.0;
    selectionLayer.hidden = YES;

    CATextLayer *textLayer = [CATextLayer new];
    textLayer.allowsHitTesting = NO;
    textLayer.actions = noAnimActions;
    textLayer.wrapped = NO;
    textLayer.truncationMode = kCATruncationNone;
    textLayer.contentsScale = (_scaleFactor > 0.0f) ? _scaleFactor : 2.0;
    CGColorRef defaultFg = _foregroundColor ? CGColorRetain(_foregroundColor) : CGColorCreateGenericGray(1.0, 1.0);
    textLayer.foregroundColor = defaultFg;
    CGColorRelease(defaultFg);
    if (_type == 1) {
        textLayer.alignmentMode = _layoutRTL ? kCAAlignmentRight : kCAAlignmentLeft;
    } else {
        textLayer.alignmentMode = kCAAlignmentCenter;
    }

    CALayer *caretLayer = [CALayer new];
    caretLayer.allowsHitTesting = NO;
    caretLayer.actions = noAnimActions;
    CGColorRef caretColor = CGColorCreateGenericGray(1.0, 0.92);
    caretLayer.backgroundColor = caretColor;
    CGColorRelease(caretColor);
    caretLayer.hidden = YES;

    [host addSublayer:selectionLayer];
    [host addSublayer:textLayer];
    [host addSublayer:caretLayer];

    st.selectionLayer = selectionLayer;
    st.textLayer = textLayer;
    st.caretLayer = caretLayer;
}

- (CTFontRef)_copyEffectiveCTFont {
    double size = (_fontSize > 0.0) ? _fontSize : ((_type == 1) ? 14.0 : 28.0);
    if (_font) {
        CFTypeRef f = (__bridge CFTypeRef)_font;
        CFTypeID tid = CFGetTypeID(f);
        if (tid == CTFontGetTypeID()) {
            return (CTFontRef)CFRetain(f);
        } else if (tid == CGFontGetTypeID()) {
            return CTFontCreateWithGraphicsFont((CGFontRef)f, size, NULL, NULL);
        } else if (tid == CFStringGetTypeID()) {
            return CTFontCreateWithName((CFStringRef)f, size, NULL);
        } else if ([_font isKindOfClass:[NSFont class]]) {
            return (CTFontRef)CFRetain((__bridge CTFontRef)_font);
        }
    }
    return CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size, NULL);
}

- (double)_measureWidthOfString:(NSString *)str {
    if (!str || str.length == 0) {
        return 0.0;
    }
    CTFontRef ctFont = [self _copyEffectiveCTFont];
    if (!ctFont) {
        return 0.0;
    }
    NSDictionary *attrs = @{ (__bridge id)kCTFontAttributeName: (__bridge id)ctFont };
    NSAttributedString *attrStr = [[NSAttributedString alloc] initWithString:str attributes:attrs];
    double width = 0.0;
    if (attrStr) {
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attrStr);
        if (line) {
            width = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
            CFRelease(line);
        }
    }
    CFRelease(ctFont);
    return width;
}

- (BOOL)_shouldShowCaret {
    return (_textFieldActive != 0) && (_hasFocus != 0 || _type == 1);
}

- (void)_startCaretBlink {
    _ECTextInputLocalState *st = [self _localState];
    [st stopBlinkTimer];
    st.caretVisible = YES;
    if (![self _shouldShowCaret] || _queueEvents) {
        st.caretLayer.hidden = YES;
        return;
    }
    __weak ECTextInputLayer *weakSelf = self;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.53 * NSEC_PER_SEC)), (uint64_t)(0.53 * NSEC_PER_SEC), (uint64_t)(0.05 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        ECTextInputLayer *strongSelf = weakSelf;
        if (!strongSelf) return;
        _ECTextInputLocalState *s = [strongSelf _localState];
        if (![strongSelf _shouldShowCaret] || strongSelf->_queueEvents) {
            s.caretLayer.hidden = YES;
            [s stopBlinkTimer];
            return;
        }
        s.caretVisible = !s.caretVisible;
        BOOL ch = ECDisableActionsBegin();
        s.caretLayer.hidden = (s.selectionRange.length > 0) || !s.caretVisible;
        ECDisableActionsEnd(ch);
    });
    st.blinkTimer = timer;
    dispatch_resume(timer);
}

- (void)_syncLocalEditorVisuals {
    [self _setupLocalEditorLayers];
    _ECTextInputLocalState *st = [self _localState];

    NSString *text = _stringValue ?: @"";
    if (st.caretIndex > text.length) {
        st.caretIndex = text.length;
    }
    if (NSMaxRange(st.selectionRange) > text.length) {
        st.selectionRange = NSMakeRange(0, 0);
    }

    double textWidth = [self _measureWidthOfString:text];
    _actualWidth = ceil(textWidth) + 8.0;

    CTFontRef ctFont = [self _copyEffectiveCTFont];
    double fontHeight = (_fontSize > 0.0) ? _fontSize : ((_type == 1) ? 14.0 : 28.0);
    double lineHeight = ceil(fontHeight * 1.25);
    if (ctFont) {
        lineHeight = ceil(CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont) + CTFontGetLeading(ctFont));
    }

    CGRect hostBounds = [(CALayer *)_hostLayer bounds];
    BOOL changed = ECDisableActionsBegin();

    st.textLayer.contentsScale = (_scaleFactor > 0.0f) ? _scaleFactor : 2.0;
    if (ctFont) {
        st.textLayer.font = ctFont;
        st.textLayer.fontSize = CTFontGetSize(ctFont);
    } else if (_fontSize > 0.0) {
        st.textLayer.fontSize = _fontSize;
    }
    if (_foregroundColor) {
        st.textLayer.foregroundColor = _foregroundColor;
    } else {
        CGColorRef white = CGColorCreateGenericGray(1.0, 1.0);
        st.textLayer.foregroundColor = white;
        CGColorRelease(white);
    }
    st.textLayer.string = text;
    st.textLayer.alignmentMode = (_type == 1) ? (_layoutRTL ? kCAAlignmentRight : kCAAlignmentLeft) : kCAAlignmentCenter;

    double textY = floor((hostBounds.size.height - lineHeight) * 0.5);
    if (textY < 0.0) textY = 0.0;
    double visualTextY = textY;

    double contentOriginX = 0.0;
    if (_type == 1) {
        st.textLayer.shadowOpacity = 0.0f;
        double availableW = hostBounds.size.width;
        double scrollOffset = 0.0;
        double caretPrefixW = [self _measureWidthOfString:[text substringToIndex:st.caretIndex]];
        if (!_layoutRTL) {
            if (caretPrefixW > availableW - 4.0) {
                scrollOffset = caretPrefixW - (availableW - 4.0);
            }
            contentOriginX = -scrollOffset;
            st.textLayer.frame = CGRectMake(contentOriginX, textY, fmax(availableW, textWidth + 8.0), lineHeight);
        } else {
            st.textLayer.frame = CGRectMake(0.0, textY, availableW, lineHeight);
            contentOriginX = availableW - textWidth;
        }
    } else {
        // Match ECSBLabelLayer's exact vertical layout (topMargin=2, bottomMargin=2, shadow (0,-1) blur 2)
        // so activating folder rename has ZERO downward text shift and ZERO synthetic outline box!
        CGColorRef shadowColor = CGColorCreateGenericGray(0.0, 0.2);
        st.textLayer.shadowColor = shadowColor;
        if (shadowColor) CGColorRelease(shadowColor);
        st.textLayer.shadowOffset = CGSizeMake(0.0, -1.0);
        st.textLayer.shadowRadius = 2.0;
        st.textLayer.shadowOpacity = 1.0f;

        double drawW = fmax(hostBounds.size.width, textWidth + 8.0);
        double drawX = floor((hostBounds.size.width - drawW) * 0.5);
        double labelInnerH = fmax(lineHeight, hostBounds.size.height - 4.0);
        st.textLayer.frame = CGRectMake(drawX, 2.0, drawW, labelInnerH);
        contentOriginX = (hostBounds.size.width - textWidth) * 0.5;
        // CATextLayer draws glyphs top-aligned inside its frame (y-up coordinate system)
        visualTextY = (2.0 + labelInnerH) - lineHeight;
    }

    if ([self _shouldShowCaret] && !_queueEvents) {
        if (st.selectionRange.length > 0) {
            NSString *beforeSel = [text substringToIndex:st.selectionRange.location];
            NSString *selStr = [text substringWithRange:st.selectionRange];
            double selStartX = contentOriginX + [self _measureWidthOfString:beforeSel];
            double selW = [self _measureWidthOfString:selStr];
            st.selectionLayer.frame = CGRectMake(floor(selStartX) - 1.0, visualTextY - 1.0, ceil(selW) + 2.0, lineHeight + 2.0);
            st.selectionLayer.hidden = NO;
            st.caretLayer.hidden = YES;
        } else {
            st.selectionLayer.hidden = YES;
            NSString *prefix = [text substringToIndex:st.caretIndex];
            double caretX = contentOriginX + [self _measureWidthOfString:prefix];
            if (_type == 1 && _layoutRTL) {
                caretX = hostBounds.size.width - [self _measureWidthOfString:prefix] - 1.5;
            }
            if (caretX < 0.0) caretX = 0.0;
            if (caretX > hostBounds.size.width - 1.5) caretX = hostBounds.size.width - 1.5;
            st.caretLayer.frame = CGRectMake(round(caretX), visualTextY + 1.0, 1.5, fmax(10.0, lineHeight - 2.0));
            st.caretLayer.hidden = !st.caretVisible;
        }
    } else {
        st.selectionLayer.hidden = YES;
        st.caretLayer.hidden = YES;
    }

    // Stock Apple Dock folder rename (type 0) has NO border/box around the title.
    if (_type == 0) {
        self.borderWidth = 0.0;
        self.borderColor = NULL;
        self.backgroundColor = NULL;
    }

    if (ctFont) {
        CFRelease(ctFont);
    }
    ECDisableActionsEnd(changed);
}

+ (id)layerForHelperPID:(int)pid {
    for (ECTextInputLayer *layer in sECTextInputLayers) {
        if (layer->_pid == pid) {
            return layer;
        }
    }
    return nil;
}

- (id)initWithCGSize:(CGSize)size type:(long long)type scaleFactor:(float)scaleFactor layoutRTL:(BOOL)layoutRTL containerWindow:(id)containerWindow {
    self = [super init];
    if (self) {
        if (!sECTextInputLayers) {
            sECTextInputLayers = [[NSHashTable alloc] initWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPersonality capacity:0];
        }
        [sECTextInputLayers addObject:self];

        _type = type;
        _size = size;
        uuid_generate(_connection_uuid);

        // Use a standard CALayer as host layer for in-process rendering
        _hostLayer = (CALayerHost *)[CALayer new];
        [self setEventDelegate:self];
        [(CALayer *)_hostLayer setEventDelegate:self];

        if (gEyeCandyShowBorders) {
            CGColorRef green = CGColorCreateGenericRGB(0.0, 1.0, 0.0, 1.0);
            self.borderColor = green;
            self.borderWidth = 1.0;
            CGColorRelease(green);

            CGColorRef red = CGColorCreateGenericRGB(1.0, 0.0, 0.0, 1.0);
            [(CALayer *)_hostLayer setBorderColor:red];
            [(CALayer *)_hostLayer setBorderWidth:1.0];
            CGColorRelease(red);
        }

        _layoutRTL = layoutRTL ? 1 : 0;
        _containerWindow = containerWindow;

        if (_type == 1) {
            _margin = _size.height;
            [self _setupSearchLayers];
        } else {
            _margin = 4.0;
        }

        [self addSublayer:(CALayer *)_hostLayer];
        [self setScaleFactor:scaleFactor];
        _queueEvents = 0;
        _hasFocus = 0;

        [self _setupLocalEditorLayers];
        [self _syncLocalEditorVisuals];
    }
    return self;
}

- (void)dealloc {
    [sECTextInputLayers removeObject:self];
    if (_foregroundColor) {
        CGColorRelease(_foregroundColor);
        _foregroundColor = NULL;
    }
    _font = nil;
    [self _closeConnection];

    _ECTextInputLocalState *st = objc_getAssociatedObject(self, &kECTextInputLocalStateKey);
    [st stopBlinkTimer];

    BOOL changed = ECDisableActionsBegin();
    if ([(id)_hostLayer respondsToSelector:@selector(setContextId:)]) {
        [(id)_hostLayer setContextId:0];
    }
    [(CALayer *)_hostLayer removeFromSuperlayer];
    [_magnifyLayer removeFromSuperlayer];
    [_cancelSearchLayer removeFromSuperlayer];
    [_placeholderLayer removeFromSuperlayer];
    ECDisableActionsEnd(changed);
}

- (void)_fontChanged {
    if (_placeholderLayer && _font) {
        CGColorRef gray = CGColorCreateGenericGray(1.0, 0.36);
        _placeholderAttributes = @{
            (__bridge id)kCTFontAttributeName: _font,
            (__bridge id)kCTForegroundColorAttributeName: (__bridge id)gray
        };
        _placeholderLayer.font = (__bridge CFTypeRef)_font;
        _placeholderLayer.fontSize = _fontSize;
        _placeholderLayer.foregroundColor = gray;
        CGColorRelease(gray);
    }
    [self _syncLocalEditorVisuals];
}

- (LPProcessSerialNumber)_fetchPSN {
    return _psn;
}

- (void)setStringValue:(id)stringValue {
    if (_stringValue != stringValue && ![_stringValue isEqualToString:stringValue]) {
        _stringValue = [stringValue copy];
        NSUInteger len = [_stringValue length];

        _ECTextInputLocalState *st = [self _localState];
        if (st.caretIndex > len) {
            st.caretIndex = len;
        }
        if (NSMaxRange(st.selectionRange) > len) {
            st.selectionRange = NSMakeRange(0, 0);
        }

        BOOL changed = ECDisableActionsBegin();
        _cancelSearchLayer.hidden = (len == 0);
        _placeholderLayer.hidden = (len != 0);
        if (len != 0 || !_hasFocus) {
            self.opacity = 1.0f;
        }
        ECDisableActionsEnd(changed);

        [self _syncLocalEditorVisuals];

        if (_hasConnection && !_updatingValueFromServer) {
            [self _sendStringValueMessage];
        }
    }
}

- (void)_sendStringValueMessage {
    // In-process mode: local editor already updated synchronously
}

- (void)setPlaceholderString:(id)placeholderString {
    if (_placeholderString != placeholderString) {
        _placeholderString = placeholderString;
        if (_placeholderLayer) {
            _placeholderLayer.string = placeholderString;
        }
    }
}

- (void)setFont:(id)font {
    if (_font != font) {
        _font = font;
        [self _fontChanged];
    }
}

- (void)setFontSize:(double)fontSize {
    if (_fontSize == fontSize) {
        return;
    }
    _fontSize = fontSize;
    [self _fontChanged];
}

- (void)setForegroundColor:(CGColorRef)color {
    if (_foregroundColor != color) {
        if (_foregroundColor) {
            CGColorRelease(_foregroundColor);
        }
        _foregroundColor = color;
        if (color) {
            CGColorRetain(color);
        }
        [self _syncLocalEditorVisuals];
    }
}

- (void)setTextFieldActive:(BOOL)active {
    if ((_textFieldActive ? YES : NO) == active) {
        return;
    }
    if (!active) [self vlpEndInput];
    _textFieldActive = active ? 1 : 0;
    _ECTextInputLocalState *st = [self _localState];
    st.activationGeneration += 1;
    NSUInteger gen = st.activationGeneration;
    BOOL actionsAlreadyDisabled = [CATransaction disableActions];

    BOOL changed = ECDisableActionsBegin();
    if (!active) {
        _queuedEvents = nil;
        [self _closeConnection];
        _queueEvents = 0;
        ((CALayer *)_hostLayer).hidden = NO;
        NSUInteger len = [_stringValue length];
        if (len != 0 || !_hasFocus) {
            self.opacity = 1.0f;
        }
        [st stopBlinkTimer];
        void (^vb)(BOOL) = _visibleBlock;
        if (vb) {
            vb(NO);
        }
        ECDisableActionsEnd(changed);

        if (_type == 1 && !actionsAlreadyDisabled) {
            [CATransaction begin];
            [CATransaction setAnimationDuration:0.15];
            [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
            [self layout];
            [CATransaction commit];
        } else {
            [self layout];
        }
        [self _syncLocalEditorVisuals];
        return;
    }

    _connectionInvalid = 0;
    _hasConnection = 1;
    st.caretIndex = [_stringValue length];
    st.dragAnchorIndex = st.caretIndex;
    st.caretVisible = YES;
    self.opacity = 1.0f;
    void (^vb)(BOOL) = _visibleBlock;
    if (vb) {
        vb(YES);
    }

    if (_type == 1 && !actionsAlreadyDisabled) {
        // Match authentic Launchpad: keep typed text & caret hidden/queued while the
        // magnifying glass and placeholder glide smoothly to the left, then reveal
        // and flush queued keystrokes the instant the slide finishes.
        _queueEvents = 1;
        ((CALayer *)_hostLayer).hidden = YES;
        [st stopBlinkTimer];
        ECDisableActionsEnd(changed);

        __weak ECTextInputLayer *weakSelf = self;
        [CATransaction begin];
        [CATransaction setAnimationDuration:0.15];
        [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
        [CATransaction setCompletionBlock:^{
            ECTextInputLayer *strongSelf = weakSelf;
            if (!strongSelf) return;
            _ECTextInputLocalState *cur = [strongSelf _localState];
            if (cur.activationGeneration != gen || !strongSelf->_textFieldActive) return;
            strongSelf->_queueEvents = 0;
            BOOL ch = ECDisableActionsBegin();
            ((CALayer *)strongSelf->_hostLayer).hidden = NO;
            if ([strongSelf _shouldShowCaret]) {
                cur.caretVisible = YES;
                [strongSelf _startCaretBlink];
            }
            ECDisableActionsEnd(ch);
            [strongSelf _processPendingEvents];
            [strongSelf _syncLocalEditorVisuals];
        }];
        [self layout];
        [CATransaction commit];
        [self _syncLocalEditorVisuals];
    } else {
        _queueEvents = 0;
        ((CALayer *)_hostLayer).hidden = NO;
        [self _startCaretBlink];
        ECDisableActionsEnd(changed);
        [self layout];
        [self _syncLocalEditorVisuals];
    }
}

- (void)setFadeWhenNotActive:(BOOL)fade {
    if ((_fadeWhenNotActive ? YES : NO) == fade) {
        return;
    }
    _fadeWhenNotActive = fade ? 1 : 0;
    BOOL changed = ECDisableActionsBegin();
    self.opacity = 1.0f;
    ECDisableActionsEnd(changed);
}

- (void)setHasFocus:(BOOL)hasFocus {
    if ((_hasFocus ? YES : NO) == hasFocus) {
        return;
    }
    if (!hasFocus) [self vlpEndInput];
    _hasFocus = hasFocus ? 1 : 0;
    if (hasFocus && !_textFieldActive) {
        [self setTextFieldActive:YES];
    }
    BOOL changed = ECDisableActionsBegin();
    if ([self _shouldShowCaret]) {
        self.opacity = 1.0f;
        if (!_queueEvents) {
            [self _startCaretBlink];
        }
    } else {
        [[self _localState] stopBlinkTimer];
    }
    [self _syncLocalEditorVisuals];
    ECDisableActionsEnd(changed);
}

- (void)setScaleFactor:(float)scaleFactor {
    if (_scaleFactor == scaleFactor) {
        return;
    }
    _scaleFactor = scaleFactor;
    if (_type == 1) {
        ECMultiScaleImageCache *cache = [ECMultiScaleImageCache sharedCache];

        id bgImg = [cache imageWithName:@"ectl_search_background" andScaleFactor:_scaleFactor removingOtherScaleFactors:YES];
        self.contentsScale = (double)_scaleFactor;
        self.contents = bgImg;
        if (bgImg) {
            self.cornerRadius = 0.0;
            self.borderWidth = 0.0;
            self.borderColor = NULL;
            self.backgroundColor = NULL;
        }

        NSString *loupeName = _layoutRTL ? @"ectl_search_loupe_rtl" : @"ectl_search_loupe";
        id loupeImg = [cache imageWithName:loupeName andScaleFactor:_scaleFactor removingOtherScaleFactors:YES];
        _magnifyLayer.contentsScale = (double)_scaleFactor;
        _magnifyLayer.contents = loupeImg;

        id closeImg = [cache imageWithName:@"ectl_search_close" andScaleFactor:_scaleFactor removingOtherScaleFactors:YES];
        _cancelSearchLayer.contentsScale = (double)_scaleFactor;
        _cancelSearchLayer.contents = closeImg;

        _placeholderLayer.contentsScale = (double)scaleFactor;
    }
    [self _syncLocalEditorVisuals];
}

- (void)invalidate {
    [self _closeConnection];
}

- (void)registerContext:(unsigned int)contextId window:(unsigned int)windowId {
    _windowID = windowId;
    if ([(id)_hostLayer respondsToSelector:@selector(setContextId:)]) {
        [(id)_hostLayer setContextId:contextId];
    }
    if (contextId != 0) {
        [self _synchronizeWindowLocation];
    }
    void (^vb)(BOOL) = _visibleBlock;
    if (vb) {
        vb(contextId != 0);
    }
}

- (void)_getStringValueWithBlock:(id)block {
    void (^completion)(NSString *, double, BOOL) = block;
    if (completion) {
        completion(_stringValue ?: @"", _actualWidth, NO);
    }
}

- (CGRect)_getHostFrame {
    CGRect hostFrame = _hostLayer ? [(CALayer *)_hostLayer frame] : CGRectZero;
    CGRect rootRect = [self convertRect:hostFrame toLayer:nil];
    if (!_containerWindow) {
        return CGRectZero;
    }
    return [_containerWindow convertRectToGlobal:rootRect];
}

- (void)_synchronizeWindowLocation {
    if (_hasConnection) {
        _globalHostFrame = [self _getHostFrame];
    }
}

- (void)_setupSearchLayers {
    ECMultiScaleImageCache *cache = [ECMultiScaleImageCache sharedCache];
    id bgImg = (_scaleFactor > 0.0f)
        ? [cache imageWithName:@"ectl_search_background" andScaleFactor:_scaleFactor removingOtherScaleFactors:YES]
        : nil;
    self.contentsScale = (double)_scaleFactor;
    self.contentsCenter = CGRectMake(0.5, 0.0, 0.0, 1.0);
    self.contents = bgImg;

    _magnifyLayer = [CALayer new];
    _cancelSearchLayer = [CALayer new];
    [_cancelSearchLayer setEventDelegate:self];

    NSString *loupeName = _layoutRTL ? @"ectl_search_loupe_rtl" : @"ectl_search_loupe";
    id loupeImg = [cache imageWithName:loupeName andScaleFactor:_scaleFactor removingOtherScaleFactors:YES];
    _magnifyLayer.contentsScale = (double)_scaleFactor;
    _magnifyLayer.contents = loupeImg;
    _magnifyLayer.contentsGravity = kCAGravityResizeAspect;

    id closeImg = [cache imageWithName:@"ectl_search_close" andScaleFactor:_scaleFactor removingOtherScaleFactors:YES];
    _cancelSearchLayer.contentsScale = (double)_scaleFactor;
    _cancelSearchLayer.contents = closeImg;
    _cancelSearchLayer.contentsGravity = kCAGravityResizeAspect;
    [_cancelSearchLayer setEventDelegate:self];
    _cancelSearchLayer.hidden = YES;
    _cancelSearchLayer.opacity = 0.3f;

    _placeholderLayer = [ECTextLayer new];

    [self addSublayer:_placeholderLayer];
    [self addSublayer:_magnifyLayer];
    [self addSublayer:_cancelSearchLayer];

    if (gEyeCandyShowBorders) {
        CGColorRef blue = CGColorCreateGenericRGB(0.0, 0.0, 1.0, 1.0);
        _placeholderLayer.borderColor = blue;
        _placeholderLayer.borderWidth = 1.0;
        CGColorRelease(blue);
    }

    [self layout];
}

- (void)_darkenCancelLayer:(BOOL)darken {
    _cancelSearchLayer.opacity = darken ? 1.0f : 0.3f;
}

- (void)_updateStringValue:(id)value width:(double)width complete:(BOOL)complete {
    _updatingValueFromServer = 1;
    [self setStringValue:value];
    _updatingValueFromServer = 0;
    [self setActualWidth:width];
    if (complete) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"ECTextInputLayerEditingCompleteNotification" object:self];
    }
}

- (void)_updateStringValue {
    [self _getStringValueWithBlock:^(NSString *val, double width, BOOL complete) {
        [self _updateStringValue:val width:width complete:complete];
    }];
}

- (void)_processPendingEvents {
    if (_queuedEvents) {
        NSMutableArray *events = _queuedEvents;
        _queuedEvents = nil;
        for (id rawEv in events) {
            ECEvent *wrapped = [[ECEvent alloc] initWithEvent:rawEv hitLayer:self hitWindow:_containerWindow session:nil];
            [self handleKeyEvent:wrapped];
        }
    }
}

- (void)layout {
    CGRect bounds = self.bounds;
    [(CALayer *)_hostLayer setFrame:CGRectMake(_margin, 0.0, bounds.size.width - (_margin + _margin), bounds.size.height)];

    if (_type != 1) {
        [self _syncLocalEditorVisuals];
        return;
    }

    CGSize prefSize = [_placeholderLayer preferredFrameSize];
    double placeholderW = prefSize.width;
    double placeholderH = prefSize.height;

    if (_placeholderAttributes) {
        NSString *pStr = [_placeholderLayer string];
        if (pStr) {
            NSAttributedString *attrStr = [[NSAttributedString alloc] initWithString:pStr attributes:_placeholderAttributes];
            if (attrStr) {
                CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attrStr);
                if (line) {
                    CGFloat ascent = 0.0, descent = 0.0, leading = 0.0;
                    CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
                    placeholderH = ceil(ascent + descent + leading);
                    CFRelease(line);
                }
            }
        }
    }

    CGRect placeholderFrame;
    CGRect magnifyFrame;
    double cancelX;

    double magY = round(CGRectGetMidY(bounds) - 6.0 - 1.0 + 2.0) - 1.0;

    if (!_textFieldActive) {
        double midX = CGRectGetMidX(bounds) - placeholderW * 0.5;
        if (!_layoutRTL) {
            placeholderFrame = CGRectMake(midX + 12.0, 4.0, placeholderW, placeholderH);
            magnifyFrame = CGRectMake(CGRectGetMinX(placeholderFrame) - 20.0, magY, 12.0, 12.0);
            cancelX = CGRectGetWidth(bounds) - 14.0 - 6.0;
        } else {
            placeholderFrame = CGRectMake(midX - 12.0, 4.0, placeholderW, placeholderH);
            magnifyFrame = CGRectMake(CGRectGetMaxX(placeholderFrame) + 8.0, magY, 12.0, 12.0);
            cancelX = 6.0;
        }
    } else {
        if (!_layoutRTL) {
            magnifyFrame = CGRectMake(7.0, magY, 12.0, 12.0);
            placeholderFrame = CGRectMake(CGRectGetMaxX(magnifyFrame) + 8.0, 4.0, placeholderW, placeholderH);
            cancelX = CGRectGetWidth(bounds) - 14.0 - 6.0;
        } else {
            magnifyFrame = CGRectMake(CGRectGetWidth(bounds) - 19.0, magY, 12.0, 12.0);
            placeholderFrame = CGRectMake(CGRectGetMinX(magnifyFrame) - (placeholderW + 8.0), 4.0, placeholderW, placeholderH);
            cancelX = 6.0;
        }
    }

    double cancelY = round(CGRectGetMidY(bounds) - 7.0 - 1.0 + 2.0) - 1.0;
    CGRect cancelFrame = CGRectMake(cancelX, cancelY, 14.0, 14.0);

    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
    _placeholderLayer.frame = placeholderFrame;
    _magnifyLayer.frame = magnifyFrame;
    _cancelSearchLayer.frame = cancelFrame;

    [self _syncLocalEditorVisuals];
}

- (void)selectAllText {
    _ECTextInputLocalState *st = [self _localState];
    NSUInteger len = [_stringValue length];
    st.selectionRange = NSMakeRange(0, len);
    st.caretIndex = len;
    [self _syncLocalEditorVisuals];
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];
    [self layout];
    [self _synchronizeWindowLocation];
}

- (void)layoutSublayers {
    [super layoutSublayers];
    [self _synchronizeWindowLocation];
}

- (void)_ensureConnection {
    if (!_hasConnection && !_connectionInvalid) {
        [self _doCommunicationSetup];
    }
}

- (void)_sendSetMiniViewMessage {
    _globalHostFrame = [self _getHostFrame];
}

- (void)_doCommunicationSetup {
    _hasConnection = 1;
    _queueEvents = 0;
    [self _setupLocalEditorLayers];
    [self _syncLocalEditorVisuals];
}

- (void)_setupConnection {
    [self _ensureConnection];
}

- (void)_closeConnection {
    if (_connection) {
        xpc_connection_cancel(_connection);
        uuid_generate(_connection_uuid);
        _connection = nil;
    }
    _hasConnection = 0;
    _connectionInvalid = 0;
    _hasFocus = 0;
    _textFieldActive = 0;
    _queueEvents = 0;
    [[self _localState] stopBlinkTimer];
}

- (void)_forwardEvent:(id)event {
    // Handled directly in-process by mouse and keyboard methods
}

- (NSUInteger)_characterIndexForLocalPoint:(CGPoint)pt {
    NSString *text = _stringValue ?: @"";
    if (text.length == 0) return 0;

    CGRect hostBounds = [(CALayer *)_hostLayer bounds];
    double textWidth = [self _measureWidthOfString:text];
    double startX = (_type == 1) ? (_layoutRTL ? (hostBounds.size.width - textWidth) : 0.0)
                                 : ((hostBounds.size.width - textWidth) * 0.5);
    double relX = pt.x - startX;
    if (relX <= 0.0) return 0;
    if (relX >= textWidth) return text.length;

    NSUInteger bestIdx = text.length;
    double prevW = 0.0;
    for (NSUInteger i = 1; i <= text.length; i++) {
        double w = [self _measureWidthOfString:[text substringToIndex:i]];
        if (relX < (prevW + w) * 0.5) {
            bestIdx = i - 1;
            break;
        }
        prevW = w;
    }
    return bestIdx;
}

- (CGPoint)_localHostPointFromEvent:(id)event {
    CGPoint globalLoc = [(ECEvent *)event location];
    CGPoint rootPt = _containerWindow ? [_containerWindow convertPointFromGlobal:globalLoc] : globalLoc;
    return [(CALayer *)_hostLayer convertPoint:rootPt fromLayer:nil];
}

- (NSRange)_wordRangeAtIndex:(NSUInteger)idx inString:(NSString *)text {
    if (text.length == 0) return NSMakeRange(0, 0);
    if (idx >= text.length) idx = text.length - 1;
    NSCharacterSet *wordChars = [NSCharacterSet alphanumericCharacterSet];
    BOOL onWord = [wordChars characterIsMember:[text characterAtIndex:idx]];
    NSUInteger start = idx;
    while (start > 0 && ([wordChars characterIsMember:[text characterAtIndex:start - 1]] == onWord)) {
        start--;
    }
    NSUInteger end = idx + 1;
    while (end < text.length && ([wordChars characterIsMember:[text characterAtIndex:end]] == onWord)) {
        end++;
    }
    return NSMakeRange(start, end - start);
}

- (NSUInteger)_previousWordBoundaryFromIndex:(NSUInteger)idx inString:(NSString *)text {
    if (idx == 0 || text.length == 0) return 0;
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger i = idx;
    while (i > 0 && [ws characterIsMember:[text characterAtIndex:i - 1]]) {
        i--;
    }
    while (i > 0 && ![ws characterIsMember:[text characterAtIndex:i - 1]]) {
        i--;
    }
    return i;
}

- (NSUInteger)_nextWordBoundaryFromIndex:(NSUInteger)idx inString:(NSString *)text {
    NSUInteger len = text.length;
    if (idx >= len) return len;
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger i = idx;
    while (i < len && ![ws characterIsMember:[text characterAtIndex:i]]) {
        i++;
    }
    while (i < len && [ws characterIsMember:[text characterAtIndex:i]]) {
        i++;
    }
    return i;
}

- (BOOL)leftMouseDown:(id)event {
    CALayer *hit = [event hitLayer];
    if (hit == _cancelSearchLayer) {
        BOOL changed = ECDisableActionsBegin();
        [self _darkenCancelLayer:YES];
        ECDisableActionsEnd(changed);
        _mouseDownInClear = 1;
        __weak ECTextInputLayer *weakSelf = self;
        [[ECModalEventController sharedController] addCompletionBlockOnMouseUp:^{
            ECTextInputLayer *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_mouseDownInClear) return;
            BOOL ch = ECDisableActionsBegin();
            [strongSelf _darkenCancelLayer:NO];
            ECDisableActionsEnd(ch);
            [strongSelf setStringValue:@""];
            [strongSelf layout];
            strongSelf->_mouseDownInClear = 0;
        }];
        return YES;
    }

    if (hit == (CALayer *)_hostLayer || hit == self || hit == _placeholderLayer || hit == _magnifyLayer) {
        _mouseDownInHost = 1;
        [self setHasFocus:YES];
        NSString *text = _stringValue ?: @"";
        CGPoint localPt = [self _localHostPointFromEvent:event];
        NSUInteger idx = [self _characterIndexForLocalPoint:localPt];
        _ECTextInputLocalState *st = [self _localState];
        long long clicks = [event clickCount];
        if (clicks >= 3) {
            [self selectAllText];
            st.dragAnchorIndex = 0;
        } else if (clicks == 2) {
            NSRange wr = [self _wordRangeAtIndex:idx inString:text];
            st.selectionRange = wr;
            st.dragAnchorIndex = wr.location;
            st.caretIndex = NSMaxRange(wr);
            st.caretVisible = YES;
            [self _startCaretBlink];
            [self _syncLocalEditorVisuals];
        } else if ([event shiftKeyDown]) {
            NSUInteger anchor = (st.selectionRange.length > 0)
                ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
                : st.caretIndex;
            st.dragAnchorIndex = anchor;
            st.caretIndex = idx;
            st.selectionRange = NSMakeRange(MIN(anchor, idx), (NSUInteger)labs((long)anchor - (long)idx));
            st.caretVisible = YES;
            [self _startCaretBlink];
            [self _syncLocalEditorVisuals];
        } else {
            st.caretIndex = idx;
            st.dragAnchorIndex = idx;
            st.selectionRange = NSMakeRange(0, 0);
            st.caretVisible = YES;
            [self _startCaretBlink];
            [self _syncLocalEditorVisuals];
        }
        return YES;
    }

    return YES;
}

- (BOOL)leftMouseUp:(id)event {
    if (_mouseDownInHost) {
        _mouseDownInHost = 0;
    }
    if (_mouseDownInClear) {
        BOOL changed = ECDisableActionsBegin();
        [self _darkenCancelLayer:NO];
        ECDisableActionsEnd(changed);
        if ([event hitLayer] == _cancelSearchLayer) {
            [self setStringValue:@""];
            [self layout];
        }
        _mouseDownInClear = 0;
    }
    return YES;
}

- (BOOL)leftMouseDragged:(id)event {
    if (_mouseDownInHost) {
        CGPoint localPt = [self _localHostPointFromEvent:event];
        NSUInteger idx = [self _characterIndexForLocalPoint:localPt];
        _ECTextInputLocalState *st = [self _localState];
        NSUInteger anchor = st.dragAnchorIndex;
        NSUInteger len = [_stringValue length];
        if (anchor > len) anchor = len;
        if (idx > len) idx = len;
        st.caretIndex = idx;
        st.selectionRange = NSMakeRange(MIN(anchor, idx), (NSUInteger)labs((long)anchor - (long)idx));
        st.caretVisible = YES;
        [self _syncLocalEditorVisuals];
        return YES;
    }
    return NO;
}

- (BOOL)mouseEntered:(id)event {
    if (_fadeWhenNotActive) {
        BOOL changed = ECDisableActionsBegin();
        self.opacity = 1.0f;
        ECDisableActionsEnd(changed);
    }
    return YES;
}

- (BOOL)mouseMoved:(id)event {
    return _mouseDownInHost ? YES : NO;
}

- (BOOL)mouseExited:(id)event {
    if (_fadeWhenNotActive) {
        BOOL changed = ECDisableActionsBegin();
        self.opacity = 1.0f;
        ECDisableActionsEnd(changed);
    }
    return YES;
}

- (BOOL)mouseEntered:(id)event in:(id)layer {
    return (layer == _cancelSearchLayer);
}

- (BOOL)mouseExited:(id)event in:(id)layer {
    return (layer == _cancelSearchLayer);
}

- (BOOL)leftMouseDraggedEntered:(id)event in:(id)layer {
    if (!_mouseDownInClear || layer != _cancelSearchLayer) {
        return NO;
    }
    BOOL changed = ECDisableActionsBegin();
    [self _darkenCancelLayer:YES];
    ECDisableActionsEnd(changed);
    return YES;
}

- (BOOL)leftMouseDraggedExited:(id)event in:(id)layer {
    if (!_mouseDownInClear || layer != _cancelSearchLayer) {
        return NO;
    }
    BOOL changed = ECDisableActionsBegin();
    [self _darkenCancelLayer:NO];
    ECDisableActionsEnd(changed);
    return YES;
}

- (void)vlpEndInput {
    _ECTextInputLocalState *state = [self _localState];
    state.ime.publish = nil;
    [state.context discardMarkedText];
    [state.context deactivate];
    state.context = nil;
    state.ime = nil;
    _isMarked = NO;
}

- (BOOL)vlpCompose:(CGEventRef)cg {
    if (!cg || !NSThread.isMainThread) return NO;
    NSEvent *key = [NSEvent eventWithCGEvent:cg];
    if (key.type != NSEventTypeKeyDown) return NO;
    _ECTextInputLocalState *state = [self _localState];
    if (!state.ime) {
        VLPInput *client = [VLPInput new];
        __weak ECTextInputLayer *weakLayer = self;
        client.publish = ^(VLPInput *input) {
            ECTextInputLayer *layer = weakLayer;
            if (!layer) return;
            _ECTextInputLocalState *s = [layer _localState];
            layer->_isMarked = input.hasMarkedText;
            s.caretIndex = NSMaxRange(input.selectedRange);
            s.selectionRange = input.selectedRange;
            s.caretVisible = YES;
            [layer setStringValue:input.value];
            [layer _startCaretBlink];
            [layer _syncLocalEditorVisuals];
        };
        client.anchor = ^NSRect{
            ECTextInputLayer *layer = weakLayer;
            if (!layer) return NSZeroRect;
            CALayer *caret = [layer _localState].caretLayer;
            CGRect box = [caret convertRect:caret.bounds toLayer:nil];
            CGRect r = [layer->_containerWindow convertRectToGlobal:box];
            if (r.size.height < 1) r = [layer _getHostFrame];
            return NSMakeRect(r.origin.x,NSMaxY(NSScreen.screens.firstObject.frame)-CGRectGetMaxY(r),1,MAX(16,r.size.height));
        };
        state.ime = client;
        state.context = [[NSTextInputContext alloc] initWithClient:client];
        [state.context activate];
    }
    VLPInput *client = state.ime;
    BOOL composing = client.hasMarkedText;
    if (!composing) {
        client.value = _stringValue ?: @"";
        client.selectedRange = state.selectionRange.length ? state.selectionRange : NSMakeRange(state.caretIndex,0);
    }
    client.changed = NO;
    BOOL handled = [state.context handleEvent:key];
    if (composing && !client.changed && key.keyCode == 53) {
        [client insertText:@"" replacementRange:client.markedRange];
        [state.context discardMarkedText];
    }
    return composing || handled || client.changed;
}

- (BOOL)handleKeyEvent:(id)event {
    if (!event) {
        return YES;
    }
    // Ignore key-up events (CGEventType kCGEventKeyUp == 11)
    ECEvent *ev = (ECEvent *)event;
    long long evType = [ev type];
    if (evType == kCGEventKeyUp) {
        return YES;
    }

    // While the search field's magnifying glass is sliding to the left, queue keystrokes
    // just like stock Dock's com.apple.dock.ecti handshake so text never collides with the loupe.
    if (_queueEvents && _type == 1) {
        CGEventRef rawCG = (__bridge CGEventRef)[ev event];
        if (rawCG) {
            CGEventRef copy = CGEventCreateCopy(rawCG);
            if (copy) {
                if (!_queuedEvents) {
                    _queuedEvents = [NSMutableArray array];
                }
                [_queuedEvents addObject:CFBridgingRelease(copy)];
            }
        }
        return YES;
    }

    _ECTextInputLocalState *st = [self _localState];
    NSMutableString *text = [NSMutableString stringWithString:_stringValue ?: @""];
    if (st.caretIndex > text.length) st.caretIndex = text.length;
    if (NSMaxRange(st.selectionRange) > text.length) st.selectionRange = NSMakeRange(0, 0);

    unsigned short keyData = [event keyData];
    unsigned short charCode = [event charCode];
    NSString *chars = [event characters];
    unichar ch = (chars.length > 0) ? [chars characterAtIndex:0] : charCode;
    CGEventRef rawCG = (__bridge CGEventRef)[ev event];
    int64_t vk = rawCG ? CGEventGetIntegerValueField(rawCG, kCGKeyboardEventKeycode) : -1;
    BOOL cmd = [event commandKeyDown];
    BOOL shift = [event shiftKeyDown];
    BOOL alt = [event alternateKeyDown];

    BOOL isReturn  = (vk == 36 || vk == 76 || keyData == 0x0d || keyData == 0x03 || ch == '\r' || ch == '\n' || ch == 0x03);
    BOOL isEscape  = (vk == 53 || keyData == 0x1b || ch == 0x1b);
    BOOL isBacksp  = (vk == 51 || ch == 0x7f || ch == 0x08 || keyData == 0x08);
    BOOL isFwdDel  = (vk == 117 || ch == NSDeleteFunctionKey || keyData == NSDeleteFunctionKey);
    BOOL isLeft    = (vk == 123 || ch == NSLeftArrowFunctionKey || ch == 0x1c || keyData == NSLeftArrowFunctionKey);
    BOOL isRight   = (vk == 124 || ch == NSRightArrowFunctionKey || ch == 0x1d || keyData == NSRightArrowFunctionKey);
    BOOL isDown    = (vk == 125 || ch == NSDownArrowFunctionKey || ch == 0x1f || keyData == NSDownArrowFunctionKey);
    BOOL isUp      = (vk == 126 || ch == NSUpArrowFunctionKey || ch == 0x1e || keyData == NSUpArrowFunctionKey);
    BOOL isHome    = (vk == 115 || ch == NSHomeFunctionKey || keyData == NSHomeFunctionKey);
    BOOL isEnd     = (vk == 119 || ch == NSEndFunctionKey || keyData == NSEndFunctionKey);

    BOOL printable = ch >= 0x20 && ch != 0x7f && !(ch >= 0xF700 && ch <= 0xF8FF);
    if (!cmd && (_isMarked || (printable && !isReturn && !isEscape && !isBacksp && !isFwdDel)) &&
        [self vlpCompose:rawCG]) return YES;

    // Return / Enter -> commit editing
    if (isReturn) {
        st.selectionRange = NSMakeRange(0, 0);
        [self _syncLocalEditorVisuals];
        [self _updateStringValue:[text copy] width:_actualWidth complete:YES];
        return YES;
    }

    // Escape -> clear search or finish editing
    if (isEscape) {
        if (_type == 1) {
            if (text.length > 0) {
                st.caretIndex = 0;
                st.selectionRange = NSMakeRange(0, 0);
                [self setStringValue:@""];
            } else {
                [self setHasFocus:NO];
                [self setTextFieldActive:NO];
            }
        } else {
            st.selectionRange = NSMakeRange(0, 0);
            [self _updateStringValue:[text copy] width:_actualWidth complete:YES];
        }
        return YES;
    }

    // Command shortcuts (Cmd+A, Cmd+C, Cmd+X, Cmd+V, Cmd+Arrows, Cmd+Backspace)
    if (cmd) {
        NSString *lower = [chars lowercaseString];
        if ([lower isEqualToString:@"a"]) {
            [self selectAllText];
            return YES;
        }
        if ([lower isEqualToString:@"c"]) {
            if (st.selectionRange.length > 0) {
                NSString *sub = [text substringWithRange:st.selectionRange];
                NSPasteboard *pb = [NSPasteboard generalPasteboard];
                [pb clearContents];
                [pb setString:sub forType:NSPasteboardTypeString];
            }
            return YES;
        }
        if ([lower isEqualToString:@"x"]) {
            if (st.selectionRange.length > 0) {
                NSString *sub = [text substringWithRange:st.selectionRange];
                NSPasteboard *pb = [NSPasteboard generalPasteboard];
                [pb clearContents];
                [pb setString:sub forType:NSPasteboardTypeString];
                [text deleteCharactersInRange:st.selectionRange];
                st.caretIndex = st.selectionRange.location;
                st.selectionRange = NSMakeRange(0, 0);
                [self setStringValue:[text copy]];
            }
            return YES;
        }
        if ([lower isEqualToString:@"v"]) {
            NSString *pasted = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
            if (pasted.length > 0) {
                pasted = [[pasted componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
                if (st.selectionRange.length > 0) {
                    [text replaceCharactersInRange:st.selectionRange withString:pasted];
                    st.caretIndex = st.selectionRange.location + pasted.length;
                    st.selectionRange = NSMakeRange(0, 0);
                } else {
                    [text insertString:pasted atIndex:st.caretIndex];
                    st.caretIndex += pasted.length;
                }
                [self setStringValue:[text copy]];
            }
            return YES;
        }
        if (isLeft || isUp) {
            NSUInteger anchor = (st.selectionRange.length > 0)
                ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
                : st.caretIndex;
            st.selectionRange = shift ? NSMakeRange(0, anchor) : NSMakeRange(0, 0);
            st.caretIndex = 0;
            st.caretVisible = YES;
            [self _startCaretBlink];
            [self _syncLocalEditorVisuals];
            return YES;
        }
        if (isRight || isDown) {
            NSUInteger anchor = (st.selectionRange.length > 0)
                ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
                : st.caretIndex;
            st.selectionRange = shift ? NSMakeRange(anchor, text.length - anchor) : NSMakeRange(0, 0);
            st.caretIndex = text.length;
            st.caretVisible = YES;
            [self _startCaretBlink];
            [self _syncLocalEditorVisuals];
            return YES;
        }
        if (isBacksp) {
            if (st.selectionRange.length > 0) {
                [text deleteCharactersInRange:st.selectionRange];
                st.caretIndex = st.selectionRange.location;
                st.selectionRange = NSMakeRange(0, 0);
            } else if (st.caretIndex > 0) {
                [text deleteCharactersInRange:NSMakeRange(0, st.caretIndex)];
                st.caretIndex = 0;
            }
            [self setStringValue:[text copy]];
            return YES;
        }
        return YES;
    }

    // Backspace
    if (isBacksp) {
        if (st.selectionRange.length > 0) {
            [text deleteCharactersInRange:st.selectionRange];
            st.caretIndex = st.selectionRange.location;
            st.selectionRange = NSMakeRange(0, 0);
            [self setStringValue:[text copy]];
        } else if (st.caretIndex > 0) {
            NSUInteger deleteStart = st.caretIndex - 1;
            if (alt) {
                deleteStart = [self _previousWordBoundaryFromIndex:st.caretIndex inString:text];
            } else {
                NSRange comp = [text rangeOfComposedCharacterSequenceAtIndex:deleteStart];
                deleteStart = comp.location;
            }
            [text deleteCharactersInRange:NSMakeRange(deleteStart, st.caretIndex - deleteStart)];
            st.caretIndex = deleteStart;
            [self setStringValue:[text copy]];
        }
        st.caretVisible = YES;
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
        return YES;
    }

    // Forward Delete
    if (isFwdDel) {
        if (st.selectionRange.length > 0) {
            [text deleteCharactersInRange:st.selectionRange];
            st.caretIndex = st.selectionRange.location;
            st.selectionRange = NSMakeRange(0, 0);
            [self setStringValue:[text copy]];
        } else if (st.caretIndex < text.length) {
            NSUInteger deleteEnd = alt
                ? [self _nextWordBoundaryFromIndex:st.caretIndex inString:text]
                : NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:st.caretIndex]);
            [text deleteCharactersInRange:NSMakeRange(st.caretIndex, deleteEnd - st.caretIndex)];
            [self setStringValue:[text copy]];
        }
        st.caretVisible = YES;
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
        return YES;
    }

    // Left / Right / Up / Down / Home / End navigation (with Shift selection and Option word jump)
    if (isLeft) {
        if (st.selectionRange.length > 0 && !shift) {
            st.caretIndex = st.selectionRange.location;
            st.selectionRange = NSMakeRange(0, 0);
        } else {
            NSUInteger newIdx = alt
                ? [self _previousWordBoundaryFromIndex:st.caretIndex inString:text]
                : (st.caretIndex > 0 ? [text rangeOfComposedCharacterSequenceAtIndex:st.caretIndex - 1].location : 0);
            if (shift) {
                NSUInteger anchor = (st.selectionRange.length > 0)
                    ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
                    : st.caretIndex;
                st.selectionRange = NSMakeRange(MIN(anchor, newIdx), (NSUInteger)labs((long)anchor - (long)newIdx));
            }
            st.caretIndex = newIdx;
        }
        st.caretVisible = YES;
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
        return YES;
    }

    if (isRight) {
        if (st.selectionRange.length > 0 && !shift) {
            st.caretIndex = NSMaxRange(st.selectionRange);
            st.selectionRange = NSMakeRange(0, 0);
        } else {
            NSUInteger newIdx = alt
                ? [self _nextWordBoundaryFromIndex:st.caretIndex inString:text]
                : (st.caretIndex < text.length ? NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:st.caretIndex]) : text.length);
            if (shift) {
                NSUInteger anchor = (st.selectionRange.length > 0)
                    ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
                    : st.caretIndex;
                st.selectionRange = NSMakeRange(MIN(anchor, newIdx), (NSUInteger)labs((long)anchor - (long)newIdx));
            }
            st.caretIndex = newIdx;
        }
        st.caretVisible = YES;
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
        return YES;
    }

    if (isHome || isUp) {
        NSUInteger anchor = (st.selectionRange.length > 0)
            ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
            : st.caretIndex;
        st.selectionRange = shift ? NSMakeRange(0, anchor) : NSMakeRange(0, 0);
        st.caretIndex = 0;
        st.caretVisible = YES;
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
        return YES;
    }

    if (isEnd || isDown) {
        NSUInteger anchor = (st.selectionRange.length > 0)
            ? ((st.caretIndex == st.selectionRange.location) ? NSMaxRange(st.selectionRange) : st.selectionRange.location)
            : st.caretIndex;
        st.selectionRange = shift ? NSMakeRange(anchor, text.length - anchor) : NSMakeRange(0, 0);
        st.caretIndex = text.length;
        st.caretVisible = YES;
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
        return YES;
    }

    // Printable character insertion
    if (chars.length > 0 && ch >= 0x20 && !(ch >= 0xF700 && ch <= 0xF8FF)) {
        if (st.selectionRange.length > 0) {
            [text replaceCharactersInRange:st.selectionRange withString:chars];
            st.caretIndex = st.selectionRange.location + chars.length;
            st.selectionRange = NSMakeRange(0, 0);
        } else {
            [text insertString:chars atIndex:st.caretIndex];
            st.caretIndex += chars.length;
        }
        st.caretVisible = YES;
        [self setStringValue:[text copy]];
        [self _startCaretBlink];
        [self _syncLocalEditorVisuals];
    }

    return YES;
}

- (id)visibleBlock {
    return _visibleBlock;
}

- (void)setVisibleBlock:(id)block {
    _visibleBlock = [block copy];
    if (_visibleBlock && _textFieldActive) {
        BOOL changed = ECDisableActionsBegin();
        void (^vb)(BOOL) = _visibleBlock;
        vb(YES);
        ECDisableActionsEnd(changed);
    }
}

- (id)stringValue {
    return _stringValue;
}

- (id)placeholderString {
    return _placeholderString;
}

- (id)font {
    return _font;
}

- (double)fontSize {
    return _fontSize;
}

- (CGColorRef)foregroundColor {
    return _foregroundColor;
}

- (BOOL)textFieldActive {
    return _textFieldActive ? YES : NO;
}

- (BOOL)fadeWhenNotActive {
    return _fadeWhenNotActive ? YES : NO;
}

- (BOOL)hasFocus {
    return _hasFocus ? YES : NO;
}

- (float)scaleFactor {
    return _scaleFactor;
}

- (BOOL)isMarked {
    return _isMarked ? YES : NO;
}

- (id)containerWindow {
    return _containerWindow;
}

- (void)setContainerWindow:(id)containerWindow {
    _containerWindow = containerWindow;
}

- (LPProcessSerialNumber)psn {
    return _psn;
}

- (unsigned int)windowID {
    return _windowID;
}

- (double)actualWidth {
    return _actualWidth;
}

- (void)setActualWidth:(double)actualWidth {
    _actualWidth = actualWidth;
}

@end
