#pragma once
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, LPGlassKind) {
    LPGlassFolder, LPGlassPanel, LPGlassSearch
};

// Returns NO when the original layer should draw its own background.
BOOL LPRegisterGlass(CALayer *anchor, LPGlassKind kind);

// Mirrors the pager's horizontal travel in the same Core Animation transaction.
@interface LPPageScrollLayer : CAScrollLayer
@property(nonatomic,weak) CALayer *glassPlane;
@end
