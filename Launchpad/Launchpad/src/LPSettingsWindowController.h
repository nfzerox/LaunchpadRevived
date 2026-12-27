/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#pragma once
#import <AppKit/AppKit.h>
#import "LPSystemTriggers.h"

FOUNDATION_EXTERN NSString * const kLPPrefShowMenuBarIcon;
FOUNDATION_EXTERN NSImage *LPCreateMenuBarIconImage(void);

@interface LPSettingsWindowController : NSWindowController <NSToolbarDelegate, NSWindowDelegate>
@property (nonatomic, weak) LPSystemTriggers *triggers;
@property (nonatomic, copy) void (^onShowMenuBarIconChanged)(BOOL show);
@property (nonatomic, copy) NSUInteger (^onImportLayout)(NSArray *, NSError **);
@property (nonatomic, copy) void (^onResetLayout)(void);
@property (nonatomic, copy) void (^onClearIconCache)(void);
- (instancetype)initWithTriggers:(LPSystemTriggers *)triggers;
- (void)showSettingsWindow;
- (void)selectTabIdentifier:(NSToolbarItemIdentifier)identifier;
- (void)presentAccessibilitySheet;
@end
