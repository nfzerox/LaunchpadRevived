/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#import "LPSettingsWindowController.h"
#import "LPLayoutTransfer.h"
#import "LPAccessibilitySheetController.h"
#import "LPUpdateChecker.h"
#import <ApplicationServices/ApplicationServices.h>
#import <ServiceManagement/ServiceManagement.h>
#import <Carbon/Carbon.h>

NSString * const kLPPrefShowMenuBarIcon = @"LPRevivedShowMenuBarIcon";

static NSString * const kLPToolbarItemGeneral = @"LPGeneralSettingsTab";
static NSString * const kLPToolbarItemAbout   = @"LPAboutSettingsTab";

typedef NS_ENUM(NSInteger, LPPendingAXFeature) {
    LPPendingAXFeatureNone     = 0,
    LPPendingAXFeaturePinch    = 1,
    LPPendingAXFeatureF4       = 2,
};

NSImage *LPCreateMenuBarIconImage(void) {
    NSImage *img = [NSImage imageWithSystemSymbolName:@"square.grid.3x3.fill" accessibilityDescription:@"Launchpad"];
    img.template = YES;
    return img;
}

static NSString *LPKeyCodeDisplayString(NSInteger keyCode) {
    switch (keyCode) {
        case 49: return LPLocalized(@"settings.hotkey.space", @"Space");
        case 36: return @"↩";
        case 48: return @"⇥";
        case 51: return @"⌫";
        case 53: return @"⎋";
        case 123: return @"←";
        case 124: return @"→";
        case 125: return @"↓";
        case 126: return @"↑";
        case 122: return @"F1";
        case 120: return @"F2";
        case 99:  return @"F3";
        case 118: return @"F4";
        case 96:  return @"F5";
        case 97:  return @"F6";
        case 98:  return @"F7";
        case 100: return @"F8";
        case 101: return @"F9";
        case 109: return @"F10";
        case 103: return @"F11";
        case 111: return @"F12";
        case 0: return @"A"; case 1: return @"S"; case 2: return @"D"; case 3: return @"F";
        case 4: return @"H"; case 5: return @"G"; case 6: return @"Z"; case 7: return @"X";
        case 8: return @"C"; case 9: return @"V"; case 11: return @"B"; case 12: return @"Q";
        case 13: return @"W"; case 14: return @"E"; case 15: return @"R"; case 16: return @"Y";
        case 17: return @"T"; case 18: return @"1"; case 19: return @"2"; case 20: return @"3";
        case 21: return @"4"; case 22: return @"6"; case 23: return @"5"; case 24: return @"=";
        case 25: return @"9"; case 26: return @"7"; case 27: return @"-"; case 28: return @"8";
        case 29: return @"0"; case 30: return @"]"; case 31: return @"O"; case 32: return @"U";
        case 33: return @"["; case 34: return @"I"; case 35: return @"P"; case 37: return @"L";
        case 38: return @"J"; case 39: return @"'"; case 40: return @"K"; case 41: return @";";
        case 42: return @"\\"; case 43: return @","; case 44: return @"/"; case 45: return @"N";
        case 46: return @"M"; case 47: return @"."; case 50: return @"`";
        default: return [NSString stringWithFormat:@"#%ld", (long)keyCode];
    }
}

static NSString *LPHotkeyFormatted(NSInteger keyCode, NSEventModifierFlags mods) {
    if (keyCode < 0) return @"";
    NSMutableString *s = [NSMutableString string];
    if (mods & NSEventModifierFlagControl) [s appendString:@"⌃"];
    if (mods & NSEventModifierFlagOption)  [s appendString:@"⌥"];
    if (mods & NSEventModifierFlagShift)   [s appendString:@"⇧"];
    if (mods & NSEventModifierFlagCommand) [s appendString:@"⌘"];
    [s appendString:LPKeyCodeDisplayString(keyCode)];
    return s;
}

#pragma mark - Interactive Shortcut Recorder Control (native macOS field look)

@interface LPHotkeyRecorderView : NSView
@property (nonatomic, assign) NSInteger keyCode;
@property (nonatomic, assign) NSEventModifierFlags modifiers;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, copy) void (^onChange)(NSInteger keyCode, NSEventModifierFlags modifiers);
@end

@implementation LPHotkeyRecorderView {
    NSTextField *_label;
    NSButton *_clearBtn;
    id _keyMonitor;
}

- (instancetype)initWithKeyCode:(NSInteger)keyCode modifiers:(NSEventModifierFlags)modifiers {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 180, 24)])) {
        _keyCode = keyCode;
        _modifiers = modifiers;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 5.0;
        self.layer.borderWidth = 0.5;

        _label = [NSTextField labelWithString:@""];
        _label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        _label.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_label];

        _clearBtn = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark.circle.fill"
                                                         accessibilityDescription:LPLocalized(@"common.clear", @"Clear")]
                                       target:self
                                       action:@selector(_clearClicked:)];
        _clearBtn.bordered = NO;
        _clearBtn.contentTintColor = NSColor.tertiaryLabelColor;
        _clearBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_clearBtn];

        [NSLayoutConstraint activateConstraints:@[
            [self.widthAnchor constraintEqualToConstant:180.0],
            [self.heightAnchor constraintEqualToConstant:24.0],
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:9.0],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_clearBtn.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
            [_clearBtn.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_clearBtn.widthAnchor constraintEqualToConstant:18.0],
            [_clearBtn.heightAnchor constraintEqualToConstant:18.0],
            [_label.trailingAnchor constraintLessThanOrEqualToAnchor:_clearBtn.leadingAnchor constant:-4.0],
        ]];

        [self _refreshUI];
    }
    return self;
}

- (void)dealloc {
    [self _stopRecording];
}

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    if (_recording) {
        self.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.10].CGColor;
        self.layer.borderColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.65].CGColor;
        self.layer.borderWidth = 1.0;
    } else {
        self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.04].CGColor;
        self.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:0.12].CGColor;
        self.layer.borderWidth = 0.5;
    }
}

- (void)_refreshUI {
    if (_recording) {
        _label.stringValue = LPLocalized(@"settings.hotkey.recording", @"Type Shortcut…");
        _label.textColor = NSColor.controlAccentColor;
        _clearBtn.hidden = YES;
    } else if (_keyCode >= 0) {
        _label.stringValue = LPHotkeyFormatted(_keyCode, _modifiers);
        _label.textColor = NSColor.labelColor;
        _clearBtn.hidden = NO;
    } else {
        _label.stringValue = LPLocalized(@"settings.hotkey.record", @"Record Shortcut");
        _label.textColor = NSColor.secondaryLabelColor;
        _clearBtn.hidden = YES;
    }
    self.needsDisplay = YES;
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (_recording) {
        [self _stopRecording];
    } else {
        [self _startRecording];
    }
}

- (void)_clearClicked:(id)sender {
    (void)sender;
    [self _stopRecording];
    _keyCode = -1;
    _modifiers = 0;
    [self _refreshUI];
    if (self.onChange) self.onChange(_keyCode, _modifiers);
}

- (void)_startRecording {
    if (_recording) return;
    _recording = YES;
    [self _refreshUI];
    __weak typeof(self) weakSelf = self;
    _keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *ev) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return ev;
        if (ev.keyCode == 53 /* Escape */) {
            [strongSelf _stopRecording];
            return nil;
        }
        NSEventModifierFlags mods = ev.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                        NSEventModifierFlagControl | NSEventModifierFlagShift);
        if (mods == 0 && ev.keyCode != 122 && ev.keyCode != 120 && ev.keyCode != 99 &&
            ev.keyCode != 118 && ev.keyCode != 96 && ev.keyCode != 97 && ev.keyCode != 98 &&
            ev.keyCode != 100 && ev.keyCode != 101 && ev.keyCode != 109 && ev.keyCode != 103 && ev.keyCode != 111) {
            return nil;
        }
        strongSelf->_keyCode = ev.keyCode;
        strongSelf->_modifiers = mods;
        [strongSelf _stopRecording];
        if (strongSelf.onChange) strongSelf.onChange(strongSelf->_keyCode, strongSelf->_modifiers);
        return nil;
    }];
}

- (void)_stopRecording {
    _recording = NO;
    if (_keyMonitor) {
        [NSEvent removeMonitor:_keyMonitor];
        _keyMonitor = nil;
    }
    [self _refreshUI];
}

@end

#pragma mark - Settings Window Controller (Classic macOS Finder Settings Layout)

@implementation LPSettingsWindowController {
    LPAccessibilitySheetController *_accessSheet;
    LPUpdateChecker *_updateChecker;
    NSNumber *_accessTrustedFresh;
    BOOL _accessChecking;
    BOOL _shownAccessTrusted;
    NSTimer *_accessPollTimer;
    LPPendingAXFeature _pendingAXFeature;

    NSView *_generalView;
    NSView *_aboutView;

    NSButton *_loginCheckbox;
    NSButton *_menuBarCheckbox;
    NSButton *_trackpadCheckbox;
    NSButton *_f4Checkbox;
    LPHotkeyRecorderView *_hotkeyRecorder;
    NSPopUpButton *_hotCornerPopup;
}

static const CGFloat LPSettingsWidth = 420.0;

- (instancetype)initWithTriggers:(LPSystemTriggers *)triggers {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, LPSettingsWidth, 360)
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    if (!(self = [super initWithWindow:window])) return nil;
    _triggers = triggers;
    _updateChecker = [[LPUpdateChecker alloc] init];

    window.delegate = self;
    window.title = LPLocalized(@"settings.window.title", @"Launchpad Settings");
    window.titleVisibility = NSWindowTitleVisible;
    window.releasedWhenClosed = NO;
    if (@available(macOS 11.0, *)) {
        window.toolbarStyle = NSWindowToolbarStylePreference;
    }

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"LPLaunchpadSettingsToolbar"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconAndLabel;
    toolbar.allowsUserCustomization = NO;
    toolbar.selectedItemIdentifier = kLPToolbarItemGeneral;
    window.toolbar = toolbar;

    _generalView = [self _buildGeneralView];
    _aboutView = [self _buildAboutView];
    [self _switchToTab:kLPToolbarItemGeneral animate:NO];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_accessMayHaveChanged:)
                                                 name:NSApplicationDidBecomeActiveNotification
                                               object:nil];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(_accessTrustChanged:)
                                                            name:@"com.apple.accessibility.api"
                                                          object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    return self;
}

- (void)dealloc {
    [_accessPollTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - NSToolbarDelegate (General | About)

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[kLPToolbarItemGeneral, kLPToolbarItemAbout];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[kLPToolbarItemGeneral, kLPToolbarItemAbout];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[kLPToolbarItemGeneral, kLPToolbarItemAbout];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    if ([itemIdentifier isEqualToString:kLPToolbarItemGeneral]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:kLPToolbarItemGeneral];
        item.label = LPLocalized(@"settings.tab.general", @"General");
        item.image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:item.label];
        item.target = self;
        item.action = @selector(_toolbarTabClicked:);
        return item;
    }
    if ([itemIdentifier isEqualToString:kLPToolbarItemAbout]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:kLPToolbarItemAbout];
        item.label = LPLocalized(@"settings.tab.about", @"About");
        item.image = [NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:item.label];
        item.target = self;
        item.action = @selector(_toolbarTabClicked:);
        return item;
    }
    return nil;
}

- (void)_toolbarTabClicked:(NSToolbarItem *)sender {
    [self _switchToTab:sender.itemIdentifier animate:NO];
}

- (void)selectTabIdentifier:(NSToolbarItemIdentifier)identifier {
    [self _switchToTab:identifier animate:NO];
}

- (void)_switchToTab:(NSToolbarItemIdentifier)identifier animate:(BOOL)animate {
    self.window.toolbar.selectedItemIdentifier = identifier;
    NSView *targetView = [identifier isEqualToString:kLPToolbarItemAbout] ? _aboutView : _generalView;
    [targetView layoutSubtreeIfNeeded];
    CGSize fit = targetView.fittingSize;
    NSSize contentSize = NSMakeSize(LPSettingsWidth, ceil(fit.height));

    NSRect newFrame = [self.window frameRectForContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)];
    NSRect oldFrame = self.window.frame;
    newFrame.origin.x = oldFrame.origin.x;
    newFrame.origin.y = NSMaxY(oldFrame) - newFrame.size.height;

    self.window.contentView = targetView;
    [self.window setFrame:newFrame display:YES animate:NO];
}

#pragma mark - Classic macOS Preference Helpers

- (NSButton *)_checkboxWithTitle:(NSString *)title action:(SEL)action {
    NSButton *cb = [NSButton checkboxWithTitle:title target:self action:action];
    cb.font = [NSFont systemFontOfSize:13.0];
    return cb;
}

- (NSTextField *)_captionLabel:(NSString *)text maxWidth:(CGFloat)maxWidth {
    NSTextField *lbl = [NSTextField wrappingLabelWithString:text];
    lbl.font = [NSFont systemFontOfSize:11.0];
    lbl.textColor = NSColor.secondaryLabelColor;
    lbl.preferredMaxLayoutWidth = maxWidth;
    lbl.selectable = NO;
    return lbl;
}

- (NSView *)_indentedView:(NSView *)child leftInset:(CGFloat)inset {
    NSView *wrap = [NSView new];
    wrap.translatesAutoresizingMaskIntoConstraints = NO;
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [wrap addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor constant:inset],
        [child.trailingAnchor constraintLessThanOrEqualToAnchor:wrap.trailingAnchor],
        [child.topAnchor constraintEqualToAnchor:wrap.topAnchor],
        [child.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor],
    ]];
    return wrap;
}

#pragma mark - General Tab (Finder Settings Style)

- (NSView *)_buildGeneralView {
    CGFloat padX = 24.0;
    CGFloat innerW = LPSettingsWidth - 2.0 * padX;

    // Group 1: "Open Launchpad with:" (indented checkboxes, matching Finder's "Show these items on the desktop:")
    NSTextField *triggersHeading = [NSTextField labelWithString:LPLocalized(@"settings.open-with", @"Open Launchpad with:")];
    triggersHeading.font = [NSFont systemFontOfSize:13.0];
    triggersHeading.textColor = NSColor.labelColor;

    _trackpadCheckbox = [self _checkboxWithTitle:LPLocalized(@"settings.trackpad-pinch", @"Five-finger pinch on trackpad")
                                          action:@selector(_trackpadCheckboxChanged:)];
    _f4Checkbox = [self _checkboxWithTitle:LPLocalized(@"settings.system-f4", @"System F4 key")
                                    action:@selector(_f4CheckboxChanged:)];

    NSView *indentedTrackpad = [self _indentedView:_trackpadCheckbox leftInset:18.0];
    NSView *indentedF4 = [self _indentedView:_f4Checkbox leftInset:18.0];

    // Hotkey & Hot Corner rows (clean Mac label + control)
    NSTextField *hotkeyHeading = [NSTextField labelWithString:LPLocalized(@"settings.hotkey.label", @"Keyboard shortcut:")];
    hotkeyHeading.font = [NSFont systemFontOfSize:13.0];
    hotkeyHeading.textColor = NSColor.labelColor;

    _hotkeyRecorder = [[LPHotkeyRecorderView alloc] initWithKeyCode:_triggers.hotkeyKeyCode modifiers:_triggers.hotkeyModifiers];
    __weak typeof(self) weakSelf = self;
    _hotkeyRecorder.onChange = ^(NSInteger kc, NSEventModifierFlags mods) {
        [weakSelf.triggers setHotkeyKeyCode:kc modifiers:mods];
    };
    NSView *indentedHotkey = [self _indentedView:_hotkeyRecorder leftInset:18.0];

    NSTextField *cornerHeading = [NSTextField labelWithString:LPLocalized(@"settings.hot-corner.label", @"Hot corner:")];
    cornerHeading.font = [NSFont systemFontOfSize:13.0];
    cornerHeading.textColor = NSColor.labelColor;

    _hotCornerPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _hotCornerPopup.font = [NSFont systemFontOfSize:13.0];
    [_hotCornerPopup addItemsWithTitles:@[
        LPLocalized(@"settings.hot-corner.off", @"Off"),
        LPLocalized(@"settings.hot-corner.top-left", @"Top Left"),
        LPLocalized(@"settings.hot-corner.top-right", @"Top Right"),
        LPLocalized(@"settings.hot-corner.bottom-left", @"Bottom Left"),
        LPLocalized(@"settings.hot-corner.bottom-right", @"Bottom Right"),
    ]];
    _hotCornerPopup.target = self;
    _hotCornerPopup.action = @selector(_hotCornerChanged:);
    [_hotCornerPopup.widthAnchor constraintEqualToConstant:180.0].active = YES;
    [self _syncHotCornerSelection];
    NSView *indentedCorner = [self _indentedView:_hotCornerPopup leftInset:18.0];

    // Divider
    NSBox *sep1 = [NSBox new];
    sep1.boxType = NSBoxSeparator;
    [sep1.widthAnchor constraintEqualToConstant:innerW].active = YES;

    // General checkboxes (Start at Login + Show menu bar icon + helper caption)
    _loginCheckbox = [self _checkboxWithTitle:LPLocalized(@"settings.start-at-login", @"Start Launchpad at login")
                                       action:@selector(_loginCheckboxChanged:)];
    if (@available(macOS 13.0, *)) {
        _loginCheckbox.state = ([SMAppService mainAppService].status == SMAppServiceStatusEnabled) ? NSControlStateValueOn : NSControlStateValueOff;
    }

    _menuBarCheckbox = [self _checkboxWithTitle:LPLocalized(@"settings.show-menu-bar-icon", @"Show icon in menu bar")
                                         action:@selector(_menuBarCheckboxChanged:)];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL showMenuBar = ([ud objectForKey:kLPPrefShowMenuBarIcon] != nil) ? [ud boolForKey:kLPPrefShowMenuBarIcon] : YES;
    _menuBarCheckbox.state = showMenuBar ? NSControlStateValueOn : NSControlStateValueOff;

    // Divider before Reset Layout
    NSBox *sep2 = [NSBox new];
    sep2.boxType = NSBoxSeparator;
    [sep2.widthAnchor constraintEqualToConstant:innerW].active = YES;

    // Reset Layout & Clear Icon Cache buttons
    NSButton *resetBtn = [NSButton buttonWithTitle:LPLocalized(@"settings.reset-layout.button", @"Reset Layout…")
                                            target:self
                                            action:@selector(_resetLayoutClicked:)];
    resetBtn.bezelStyle = NSBezelStyleRounded;

    NSButton *clearCacheBtn = [NSButton buttonWithTitle:LPLocalized(@"settings.clear-icon-cache.button", @"Clear Icon Cache")
                                                 target:self
                                                 action:@selector(_clearIconCacheClicked:)];
    clearCacheBtn.bezelStyle = NSBezelStyleRounded;

    NSPopUpButton *layouts = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    [layouts addItemsWithTitles:@[
        LPLocalized(@"layout.menu", @"Layout Database"),
        LPLocalized(@"layout.system", @"Import System Launchpad Layout…"),
        LPLocalized(@"layout.file", @"Import Database File…"),
        LPLocalized(@"layout.export", @"Export Database…"),
        LPLocalized(@"layout.restore", @"Restore Previous Layout…")
    ]];
    for (NSInteger i=1; i<layouts.numberOfItems; i++) {
        NSMenuItem *item = [layouts itemAtIndex:i];
        item.tag = i;
        item.target = self;
        item.action = @selector(_layoutTransfer:);
    }

    NSStackView *actionButtonsRow = [NSStackView stackViewWithViews:@[resetBtn, clearCacheBtn]];
    actionButtonsRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    actionButtonsRow.alignment = NSLayoutAttributeCenterY;
    actionButtonsRow.spacing = 8.0;

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        triggersHeading,
        indentedTrackpad,
        indentedF4,
        hotkeyHeading,
        indentedHotkey,
        cornerHeading,
        indentedCorner,
        sep1,
        _loginCheckbox,
        _menuBarCheckbox,
        sep2,
        layouts,
        actionButtonsRow,
    ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 8.0;
    stack.edgeInsets = NSEdgeInsetsMake(20.0, padX, 22.0, padX);

    [stack setCustomSpacing:8.0 afterView:triggersHeading];
    [stack setCustomSpacing:7.0 afterView:indentedTrackpad];
    [stack setCustomSpacing:16.0 afterView:indentedF4];
    [stack setCustomSpacing:6.0 afterView:hotkeyHeading];
    [stack setCustomSpacing:14.0 afterView:indentedHotkey];
    [stack setCustomSpacing:6.0 afterView:cornerHeading];
    [stack setCustomSpacing:18.0 afterView:indentedCorner];
    [stack setCustomSpacing:16.0 afterView:sep1];
    [stack setCustomSpacing:10.0 afterView:_loginCheckbox];
    [stack setCustomSpacing:16.0 afterView:_menuBarCheckbox];
    [stack setCustomSpacing:16.0 afterView:sep2];

    [self _refreshPermissionControls];
    return stack;
}

#pragma mark - About Tab

- (NSView *)_buildAboutView {
    CGFloat padX = 28.0;

    NSImageView *iconView = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
    [iconView.widthAnchor constraintEqualToConstant:76.0].active = YES;
    [iconView.heightAnchor constraintEqualToConstant:76.0].active = YES;

    NSTextField *titleLabel = [NSTextField labelWithString:@"Launchpad Revived"];
    titleLabel.font = [NSFont systemFontOfSize:17.0 weight:NSFontWeightBold];
    titleLabel.textColor = NSColor.labelColor;
    titleLabel.alignment = NSTextAlignmentCenter;

    NSString *shortVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0";
    NSString *buildVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"1";
    NSString *verFmt = LPLocalized(@"about.version", @"Version %1$@ (%2$@)");
    NSTextField *versionLabel = [NSTextField labelWithString:[NSString stringWithFormat:verFmt, shortVer, buildVer]];
    versionLabel.font = [NSFont systemFontOfSize:12.0];
    versionLabel.textColor = NSColor.secondaryLabelColor;
    versionLabel.alignment = NSTextAlignmentCenter;

    NSButton *updatesBtn = [NSButton buttonWithTitle:LPLocalized(@"menu.check-for-updates", @"Check for Updates…")
                                              target:self
                                              action:@selector(_checkForUpdatesClicked:)];
    updatesBtn.bezelStyle = NSBezelStyleRounded;

    NSButton *sourceBtn = [NSButton buttonWithTitle:LPLocalized(@"gesture-access.view-source-code", @"View Source Code")
                                             target:self
                                             action:@selector(_viewSourceCodeClicked:)];
    sourceBtn.bezelStyle = NSBezelStyleRounded;

    NSStackView *btnRow = [NSStackView stackViewWithViews:@[updatesBtn, sourceBtn]];
    btnRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    btnRow.spacing = 10.0;

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        iconView, titleLabel, versionLabel, btnRow
    ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 6.0;
    stack.edgeInsets = NSEdgeInsetsMake(26.0, padX, 28.0, padX);

    [stack setCustomSpacing:12.0 afterView:iconView];
    [stack setCustomSpacing:4.0 afterView:titleLabel];
    [stack setCustomSpacing:18.0 afterView:versionLabel];

    return stack;
}

#pragma mark - Permission State Sync (Auto-OFF when AX revoked!)

- (BOOL)_accessTrusted {
    return _accessTrustedFresh ? _accessTrustedFresh.boolValue : AXIsProcessTrusted();
}

- (void)_refreshPermissionControls {
    BOOL trusted = [self _accessTrusted];
    _shownAccessTrusted = trusted;

    // Five-Finger Pinch requires Accessibility; System F4 Key works via Carbon RegisterEventHotKey without AX.
    _trackpadCheckbox.state = (trusted && _triggers.fiveFingerPinchEnabled) ? NSControlStateValueOn : NSControlStateValueOff;
    _f4Checkbox.state       = _triggers.launchpadKeyEnabled ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)_syncHotCornerSelection {
    NSUInteger mask = _triggers.customHotCornersMask;
    NSInteger idx = 0;
    if (mask & (1UL << 0)) idx = 1;
    else if (mask & (1UL << 1)) idx = 2;
    else if (mask & (1UL << 2)) idx = 3;
    else if (mask & (1UL << 3)) idx = 4;
    [_hotCornerPopup selectItemAtIndex:idx];
}

#pragma mark - Actions

- (void)showSettingsWindow {
    [NSApp activateIgnoringOtherApps:YES];
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [self _confirmAccessFresh];
    [self _startPollingAccess];
}

- (void)presentAccessibilitySheet {
    if (!self.window.visible) {
        [self showSettingsWindow];
    }
    if (_accessSheet || self.window.attachedSheet) return;
    LPAccessFeature feature = (_pendingAXFeature == LPPendingAXFeatureF4)
        ? LPAccessFeatureF4Key
        : LPAccessFeatureTrackpadPinch;
    _accessSheet = [[LPAccessibilitySheetController alloc] initWithFeature:feature];
    [self _startPollingAccess];
    [self.window beginSheet:_accessSheet.window completionHandler:^(NSModalResponse response) {
        (void)response;
        self->_accessSheet = nil;
        if (![self _accessTrusted]) {
            self->_pendingAXFeature = LPPendingAXFeatureNone;
            [self _refreshPermissionControls];
        }
    }];
}

- (void)_loginCheckboxChanged:(NSButton *)sender {
    if (@available(macOS 13.0, *)) {
        SMAppService *svc = [SMAppService mainAppService];
        NSError *err = nil;
        if (sender.state == NSControlStateValueOn) {
            if (![svc registerAndReturnError:&err]) {
                NSLog(@"[Launchpad] SMAppService register error: %@", err);
            }
        } else {
            if (![svc unregisterAndReturnError:&err]) {
                NSLog(@"[Launchpad] SMAppService unregister error: %@", err);
            }
        }
    }
}

- (void)_menuBarCheckboxChanged:(NSButton *)sender {
    BOOL show = (sender.state == NSControlStateValueOn);
    [[NSUserDefaults standardUserDefaults] setBool:show forKey:kLPPrefShowMenuBarIcon];
    if (self.onShowMenuBarIconChanged) {
        self.onShowMenuBarIconChanged(show);
    }
    if (!show) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleInformational;
        alert.messageText = LPLocalized(@"settings.menu-bar-hidden.alert.title", @"Menu Bar Icon Hidden");
        alert.informativeText = LPLocalized(@"settings.menu-bar-hidden.alert.message",
                                            @"You can open Settings again by pressing ⌘, while Launchpad is open.");
        [alert addButtonWithTitle:LPLocalized(@"common.ok", @"OK")];
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
    }
}

- (void)_trackpadCheckboxChanged:(NSButton *)sender {
    BOOL wantsOn = (sender.state == NSControlStateValueOn);
    if (wantsOn && ![self _accessTrusted]) {
        // Keep OFF until AX is granted, and immediately show the user-friendly AX sheet!
        sender.state = NSControlStateValueOff;
        _pendingAXFeature = LPPendingAXFeaturePinch;
        [self presentAccessibilitySheet];
        return;
    }
    _triggers.fiveFingerPinchEnabled = wantsOn;
}

- (void)_f4CheckboxChanged:(NSButton *)sender {
    _triggers.launchpadKeyEnabled = (sender.state == NSControlStateValueOn);
}

- (void)_hotCornerChanged:(NSPopUpButton *)sender {
    NSInteger idx = sender.indexOfSelectedItem;
    NSUInteger mask = (idx >= 1 && idx <= 4) ? (1UL << (idx - 1)) : 0;
    _triggers.customHotCornersMask = mask;
}

- (void)_layoutTransfer:(NSMenuItem *)sender {
    NSInteger action = sender.tag;
    if (action == 0) return;
    NSError *error = nil;
    if (action == 3) {
        NSSavePanel *panel = NSSavePanel.savePanel;
        panel.nameFieldStringValue = @"Launchpad.sqlite";
        if (panel.runModal != NSModalResponseOK) return;
        if (![LPLayoutTransfer exportDatabase:LPLayoutTransfer.database to:panel.URL.path error:&error])
            [self presentError:error];
        return;
    }
    NSString *path = action == 4 ? LPLayoutTransfer.backup : LPLayoutTransfer.systemDatabase;
    if (action == 2) {
        NSOpenPanel *panel = NSOpenPanel.openPanel;
        panel.allowsMultipleSelection = NO;
        panel.canChooseDirectories = NO;
        if (panel.runModal != NSModalResponseOK) return;
        path = panel.URL.path;
    }
    NSAlert *alert = [NSAlert new];
    NSArray *rows = [LPLayoutTransfer readLayout:path error:&error];
    if (!rows) {
        alert.messageText = action == 4 ? LPLocalized(@"layout.noBackup", @"No readable backup found.") :
            LPLocalized(@"layout.invalid", @"Cannot read this Launchpad database.");
        alert.informativeText = path.lastPathComponent ?: @"";
        [alert runModal];
        return;
    }
    alert.messageText = [sender.title stringByReplacingOccurrencesOfString:@"…" withString:@""];
    NSString *summary = [NSString stringWithFormat:LPLocalized(@"layout.confirm",
        @"Visible apps: %lu. Matching apps will be rearranged. Other apps will go at the end. Your current layout will replace the previous backup."), (unsigned long)rows.count];
    alert.informativeText = [NSString stringWithFormat:@"%@\n%@", path.lastPathComponent, summary];
    [alert addButtonWithTitle:LPLocalized(@"layout.apply", @"Apply Layout")];
    [alert addButtonWithTitle:LPLocalized(@"common.cancel", @"Cancel")];
    if (alert.runModal != NSAlertFirstButtonReturn) return;
    NSUInteger matched = self.onImportLayout(rows, &error);
    if (!matched) {
        [self presentError:error];
        return;
    }
    NSAlert *done = [NSAlert new];
    done.messageText = [NSString stringWithFormat:LPLocalized(@"layout.success", @"Apps rearranged: %lu"),(unsigned long)matched];
    [done runModal];
}

- (void)_resetLayoutClicked:(id)sender {
    (void)sender;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = LPLocalized(@"settings.reset-layout.confirm.title", @"Reset Launchpad Layout?");
    alert.informativeText = LPLocalized(@"settings.reset-layout.confirm.message", @"This will restore the default app grid and folders. Your apps will not be deleted.");
    [alert addButtonWithTitle:LPLocalized(@"settings.reset-layout.confirm.action", @"Reset")];
    [alert addButtonWithTitle:LPLocalized(@"common.cancel", @"Cancel")];
    if (@available(macOS 11.0, *)) {
        alert.buttons.firstObject.hasDestructiveAction = YES;
    }
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn && self.onResetLayout) {
            self.onResetLayout();
        }
    }];
}

- (void)_clearIconCacheClicked:(NSButton *)sender {
    if (self.onClearIconCache) {
        self.onClearIconCache();
    }
    sender.enabled = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        sender.enabled = YES;
    });
}

- (void)_checkForUpdatesClicked:(id)sender {
    (void)sender;
    [_updateChecker checkManually:YES];
}

- (void)_viewSourceCodeClicked:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://github.com/nfzerox/LaunchpadRevived"]];
}

#pragma mark - Live Fresh-Process Accessibility Trust Verification

- (void)_startPollingAccess {
    if (_accessPollTimer) return;
    _accessPollTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                        target:self
                                                      selector:@selector(_pollAccess:)
                                                      userInfo:nil
                                                       repeats:YES];
}

- (void)_pollAccess:(NSTimer *)timer {
    if (!self.window.visible && !_accessSheet) {
        [timer invalidate];
        _accessPollTimer = nil;
        return;
    }
    [self _confirmAccessFresh];
}

- (void)_accessTrustChanged:(NSNotification *)notification {
    [self _accessMayHaveChanged:notification];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self _accessMayHaveChanged:notification];
    });
}

- (void)_accessMayHaveChanged:(NSNotification *)notification {
    if (notification) [self _confirmAccessFresh];
    BOOL trusted = [self _accessTrusted];
    if (trusted == _shownAccessTrusted) return;

    if (trusted) {
        if (_accessSheet) {
            [self.window endSheet:_accessSheet.window];
            _accessSheet = nil;
        }
        if (_pendingAXFeature == LPPendingAXFeaturePinch) {
            _triggers.fiveFingerPinchEnabled = YES;
        }
        _pendingAXFeature = LPPendingAXFeatureNone;
    }

    [self _refreshPermissionControls];
    [_triggers refreshEventTaps];
}

- (void)_confirmAccessFresh {
    if (_accessChecking) return;
    NSURL *execURL = NSBundle.mainBundle.executableURL;
    if (!execURL) return;

    NSTask *task = [NSTask new];
    task.executableURL = execURL;
    task.arguments = @[@"--check-shortcut-access"];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak typeof(self) weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        BOOL trusted = (finished.terminationReason == NSTaskTerminationReasonExit && finished.terminationStatus == 0);
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_accessChecking = NO;
            strongSelf->_accessTrustedFresh = @(trusted);
            [strongSelf _accessMayHaveChanged:nil];
        });
    };
    _accessChecking = YES;
    if (![task launchAndReturnError:nil]) {
        _accessChecking = NO;
    }
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [_accessPollTimer invalidate];
    _accessPollTimer = nil;
}

@end
