/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#import "LaunchpadMaster.h"
#import "LPGlass.h"

@interface CALayer (ECSBGroupItemLayerPrivateSPI)
@property (nonatomic) BOOL allowsHitTesting;
@end

@implementation ECSBGroupItemLayer

+ (unsigned long long)miniIconSizeForBounds:(CGRect)bounds andScaleFactor:(float)scaleFactor
{
    CGFloat inset = (CGFloat)(int)(bounds.size.width * 0.1);
    CGRect insetRect = CGRectInset(bounds, inset, inset);
    insetRect.origin.x += (bounds.size.width > 100.0) ? 2.0 : 1.0;
    insetRect.origin.y += 1.0;

    int iconSize = (int)[ECImageGridLayer iconSizeForBounds:insetRect
                                           withNumberOfRows:3
                                                 andColumns:3
                                                withSpacing:4];
    if (iconSize > 32) {
        iconSize = 32;
    }
    if (iconSize < 1) {
        iconSize = 1;
    }
    return (unsigned long long)((float)iconSize * scaleFactor);
}

- (id)initWithScaleFactor:(float)scaleFactor layoutRTL:(BOOL)layoutRTL
{
    self = [super initWithScaleFactor:scaleFactor layoutRTL:layoutRTL];
    if (self != nil) {
        [_imageLayer setContents:nil];
        [self _makeBackdropLayer];
        if (LPRegisterGlass(_backdropLayer, LPGlassFolder)) _backdropLayer.backgroundColor = NULL;
        [_jitterLayer setSublayers:@[_backdropLayer, _tintLayer, _imageLayer, _labelLayer]];
        [_backdropLayer setOpacity:1.0f];
        _groupShown = NO;

        _miniGridLayer = [[ECImageGridLayer alloc] initWithLayerSource:nil
                                                                  rows:3
                                                               columns:3
                                                               spacing:4
                                                           scaleFactor:_scaleFactor
                                                             layoutRTL:layoutRTL];
        [_miniGridLayer setAllowsHitTesting:NO];
        [_miniGridLayer setMasksToBounds:YES];

        if (gEyeCandyShowBorders) {
            [_miniGridLayer setBorderWidth:1.0];
            CGColorRef green = CGColorCreateGenericRGB(0.0, 1.0, 0.0, 1.0);
            [_miniGridLayer setBorderColor:green];
            if (green != NULL) CFRelease(green);
        }

        [_jitterLayer addSublayer:_miniGridLayer];
    }
    return self;
}

- (void)setGroup:(id)group
{
    if (_group != group) {
        _group = group;
        [_miniGridLayer setLayerSource:group];
    }
}

- (void)setGroupShown:(BOOL)groupShown
{
    if (_groupShown != groupShown) {
        _groupShown = groupShown;
    }
}

- (void)setDarkened:(BOOL)darkened
{
    if ((_darkened ? YES : NO) == (darkened ? YES : NO)) {
        return;
    }
    _darkened = darkened ? 1 : 0;
    id status = [self status];
    if (!darkened) {
        [_backdropLayer setFilters:nil];
        [_miniGridLayer setFilters:nil];
        [_statusLayer setFilters:nil];
        [_progressLayer setOpacity:1.0f];
        if (status != nil && _statusVisible) {
            [_statusLayer setOpacity:1.0f];
        }
    } else {
        CAFilter *filter = [CAFilter filterWithType:kCAFilterMultiplyColor];
        CGColorRef color = CGColorCreateGenericGray(0.4, 1.0);
        [filter setValue:(__bridge id)color forKey:@"inputColor"];
        if (color != NULL) CFRelease(color);
        NSArray *filters = filter ? @[filter] : nil;
        [_backdropLayer setFilters:filters];
        [_miniGridLayer setFilters:filters];
        [_statusLayer setFilters:filters];
        [_progressLayer setOpacity:0.2f];
    }
}

- (void)setDarkenedForDrop:(BOOL)darkened
{
    if ((_darkened ? YES : NO) == (darkened ? YES : NO)) {
        return;
    }
    _darkened = darkened ? 1 : 0;
    id status = [self status];
    if (!darkened) {
        [_imageLayer setFilters:nil];
        [_miniGridLayer scrollToTop];
        if (status != nil && _statusVisible) {
            [_statusLayer setOpacity:1.0f];
        }
    } else {
        CAFilter *filter = [CAFilter filterWithType:kCAFilterMultiplyColor];
        CGColorRef color = CGColorCreateGenericGray(0.4, 1.0);
        [filter setValue:(__bridge id)color forKey:@"inputColor"];
        if (color != NULL) CFRelease(color);
        NSArray *filters = filter ? @[filter] : nil;
        [_imageLayer setFilters:filters];
        [_miniGridLayer scrollToAvailableSpace];
        if (status != nil) {
            [_statusLayer setOpacity:0.0f];
        }
    }
}

- (void)setFaded:(BOOL)faded
{
    if ((_faded ? YES : NO) == (faded ? YES : NO)) {
        return;
    }
    _faded = faded ? 1 : 0;
    float opacity = faded ? 0.2f : 1.0f;
    [_imageLayer setOpacity:opacity];
    [_miniGridLayer setOpacity:opacity];
    [_labelLayer setOpacity:opacity];
    [_progressLayer setOpacity:opacity];
}

- (void)setHighlighted:(BOOL)highlighted
{
    if ((_highlighted ? YES : NO) == (highlighted ? YES : NO)) {
        return;
    }
    _highlighted = highlighted ? 1 : 0;
    if (!highlighted) {
        [_backdropLayer removeAnimationForKey:@"opacity"];
        [_backdropLayer setOpacity:1.0f];
        [_backdropLayer setTransform:CATransform3DIdentity];
    } else {
        BOOL changed = ECDisableActionsBegin();
        CGRect imgFrame = _imageLayer ? [_imageLayer frame] : CGRectZero;
        [_backdropLayer setFrame:imgFrame];
        ECDisableActionsEnd(changed);

        [_backdropLayer setTransform:CATransform3DMakeScale(1.1, 1.1, 1.0)];

        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
        [anim setFromValue:@(1.0f)];
        [anim setToValue:@(0.4f)];
        [anim setRepeatCount:2.0f];
        [anim setAutoreverses:YES];
        [anim setDuration:[ECModalEventController shiftKeyDown] ? 0.55 : 0.11];
        [anim setBeginTime:[_backdropLayer convertTime:CACurrentMediaTime() + 0.65 fromLayer:nil]];
        [_backdropLayer addAnimation:anim forKey:@"opacity"];
    }
}

- (void)setCloseboxVisible:(BOOL)visible
{
    if ((_closeboxVisible ? YES : NO) == (visible ? YES : NO)) {
        return;
    }
    _closeboxVisible = visible ? 1 : 0;
    BOOL changed = ECDisableActionsBegin();
    [_closeboxLayer setOpacity:0.0f];
    ECDisableActionsEnd(changed);
}

- (void)setScaleFactor:(float)scaleFactor
{
    if (_scaleFactor == scaleFactor) {
        return;
    }
    [super setScaleFactor:scaleFactor];
    [_labelLayer setScaleFactor:scaleFactor];
    [_group setScaleFactor:scaleFactor];
    [_miniGridLayer setScaleFactor:scaleFactor];
}

- (void)setLayoutRTL:(BOOL)layoutRTL
{
    if ([self layoutRTL] != layoutRTL) {
        [super setLayoutRTL:layoutRTL];
        [_group setLayoutRTL:layoutRTL];
        [_miniGridLayer setLayoutRTL:layoutRTL];
    }
}

- (void)scrollMiniGridToTop
{
    [_miniGridLayer scrollToTop];
}

- (void)scrollMiniGridToAvailableSpace
{
    [_miniGridLayer scrollToAvailableSpace];
}

- (void)purgeItemContents
{
    BOOL changed = ECDisableActionsBegin();
    [_imageLayer setContents:nil];
    [_group purgeItemContents];
    unsigned long long count = [_miniGridLayer numberOfItems];
    for (unsigned long long i = 0; i < count; i++) {
        CALayer *layer = [_miniGridLayer itemLayerAtIndex:i];
        if (layer != nil) {
            [layer setContents:nil];
        }
    }
    ECDisableActionsEnd(changed);
}

- (void)reloadItemContentsWithDataSource:(id)dataSource atIndex:(unsigned long long)index
{
    BOOL changed = ECDisableActionsBegin();
    [_group reloadItemContents];
    [_miniGridLayer layerSourceInvalidated:_group];
    ECDisableActionsEnd(changed);
}

- (void)setValue:(id)value forKey:(id)key ofItem:(id)item
{
    if ([key isEqualToString:@"miniIcon"]) {
        NSArray *pages = [[_group item] items];
        NSArray *firstPageItems = nil;
        if ([pages count] > 0) {
            firstPageItems = [pages[0] items];
        }
        NSUInteger idx = [firstPageItems indexOfObject:item];
        if (idx != NSNotFound) {
            CALayer *layer = [_miniGridLayer itemLayerAtIndex:idx];
            if (layer != nil) {
                [layer setContents:value];
            }
        }
    }
}

- (void)layout
{
    [super layout];
    CGRect imgFrame = _imageLayer ? [_imageLayer frame] : CGRectZero;
    double backdropInset = [self _backdropInsetForFrame:imgFrame];
    CGRect imgFrame2 = _imageLayer ? [_imageLayer frame] : CGRectZero;
    CGRect backdropRect = CGRectInset(imgFrame2, backdropInset, backdropInset);
    CGFloat miniInset = (CGFloat)(int)(backdropRect.size.width * 0.1);
    CGRect miniFrame = CGRectInset(backdropRect, miniInset, miniInset);
    [_miniGridLayer setFrame:miniFrame];
    [_miniGridLayer layerSourceInvalidated:_group];
}

- (BOOL)isGroupItem
{
    return YES;
}

- (void)setContentFromDataSource:(id)dataSource atIndex:(unsigned long long)index withItemInfo:(id)itemInfo
{
    id title = [dataSource gridValueForKey:@"title" atIndex:index withItemInfo:itemInfo];
    [self setTitle:title];
    id status = [dataSource gridValueForKey:@"status" atIndex:index withItemInfo:itemInfo];
    [self setStatus:status];
    id progress = [dataSource gridValueForKey:@"progress" atIndex:index withItemInfo:itemInfo];
    [self setProgress:progress];
}

- (id)group
{
    return _group;
}

- (BOOL)groupShown
{
    return _groupShown;
}

- (id)miniGridLayer
{
    return _miniGridLayer;
}

@end
