/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#pragma once
#import "LPForwardDecls.h"
#import "WAWindow.h"

@interface WALayerKitWindow : WAWindow
{
@public
    id layer; // +0xb8 ()
    id scaleFactor; // +0xc0 ()
    id context; // +0xc8 ()
}
- (id)layer;
- (void)installWallpaperLayer:(CALayer *)wallpaper;
- (id)initWithFrame:(CGRect)arg1 connection:(unsigned int)arg2 display:(unsigned int)arg3 scaleFactor:(float)arg4 tags:(unsigned long long)arg5 level:(int)arg6;
- (id)initWithFrame:(CGRect)arg1 connection:(unsigned int)arg2 display:(unsigned int)arg3 tags:(unsigned long long)arg4 level:(int)arg5;
- (void)dealloc;
- (void)setFrame:(CGRect)arg1;
- (void)setFrame:(CGRect)arg1 with:(void *)arg2;
- (void)setColorSpace:(CGColorSpaceRef)arg1;
- (CGRect)convertRectFromGlobal:(CGRect)arg1;
- (CGPoint)convertPointFromGlobal:(CGPoint)arg1;
- (CGPoint)convertPointToGlobal:(CGPoint)arg1;
- (CGRect)convertRectToGlobal:(CGRect)arg1;
- (void)updateResolutionForScaleFactor:(float)arg1 with:(void *)arg2;
- (id)initWithLocal:(unsigned int)arg1 frame:(CGRect)arg2 connection:(unsigned int)arg3;
- (id)init;
- (void)setMenuBarCoverOpacity:(float)opacity animated:(BOOL)animated duration:(double)duration timingFunction:(CAMediaTimingFunction *)timing;
- (BOOL)beginExternalDockDragForURL:(NSURL *)url deletable:(BOOL)deletable;
- (BOOL)isExternalDockDragActive;
- (NSDragOperation)lastExternalDockDragOperation;
- (void)resetExternalDockDragState;
@end
