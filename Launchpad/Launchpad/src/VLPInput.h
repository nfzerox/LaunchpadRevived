#import <AppKit/AppKit.h>

// The layer still renders the text. Only composition is delegated to AppKit.
@interface VLPInput : NSObject <NSTextInputClient>
@property(copy) NSString *value;
@property NSRange markedRange, selectedRange;
@property(copy) void (^publish)(VLPInput *);
@property(copy) NSRect (^anchor)(void);
@property BOOL changed;
@end

@implementation VLPInput
- (instancetype)init {
    if ((self=[super init])) { _value=@""; _markedRange=NSMakeRange(NSNotFound,0); }
    return self;
}
- (BOOL)hasMarkedText { return _markedRange.location!=NSNotFound && _markedRange.length>0; }
- (void)replace:(id)obj range:(NSRange)r selection:(NSRange)sel composing:(BOOL)active {
    NSString *s = [obj isKindOfClass:NSAttributedString.class] ? [obj string] : obj;
    if (![s isKindOfClass:NSString.class]) return;
    if (r.location==NSNotFound) r=self.hasMarkedText ? _markedRange : _selectedRange;
    if (r.location>_value.length || r.length>_value.length-r.location) return;
    _value=[_value stringByReplacingCharactersInRange:r withString:s];
    _markedRange=active && s.length ? NSMakeRange(r.location,s.length) : NSMakeRange(NSNotFound,0);
    NSUInteger offset=active ? MIN(sel.location,s.length) : s.length;
    _selectedRange=NSMakeRange(r.location+offset,MIN(sel.length,s.length-offset));
    _changed=YES;
    if (_publish) _publish(self);
}
- (void)setMarkedText:(id)s selectedRange:(NSRange)sel replacementRange:(NSRange)r {
    [self replace:s range:r selection:sel composing:YES];
}
- (void)insertText:(id)s replacementRange:(NSRange)r {
    [self replace:s range:r selection:NSMakeRange(0,0) composing:NO];
}
- (void)unmarkText {
    _markedRange=NSMakeRange(NSNotFound,0);
    _changed=YES;
    if (_publish) _publish(self);
}
- (void)doCommandBySelector:(SEL)command {
    if (command==@selector(cancelOperation:) && self.hasMarkedText)
        [self insertText:@"" replacementRange:_markedRange];
}
- (NSArray *)validAttributesForMarkedText { return @[]; }
- (NSUInteger)characterIndexForPoint:(NSPoint)p { return NSNotFound; }
- (NSRect)firstRectForCharacterRange:(NSRange)r actualRange:(NSRangePointer)outRange {
    if (outRange) *outRange=NSMakeRange(MIN(r.location,_value.length),0);
    return _anchor ? _anchor() : NSZeroRect;
}
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)r actualRange:(NSRangePointer)outRange {
    if (r.location>_value.length) return nil;
    r.length=MIN(r.length,_value.length-r.location);
    if (outRange) *outRange=r;
    return [[NSAttributedString alloc] initWithString:[_value substringWithRange:r]];
}
@end
