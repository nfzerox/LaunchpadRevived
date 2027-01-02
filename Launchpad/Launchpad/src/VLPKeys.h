#import <Foundation/Foundation.h>
static BOOL VLPPinyin(NSString *name, NSString *query) {
    if (!name.length || !query.length) return NO;
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 2048; });
    NSArray *keys = [cache objectForKey:name];
    if (!keys) {
        BOOL han = NO;
        for (NSUInteger i=0; i<name.length; i++) {
            unichar c = [name characterAtIndex:i];
            if (c>=0x3400 && c<=0x9fff) { han=YES; break; }
        }
        keys = @[];
        if (han) {
            NSMutableString *str = [name mutableCopy];
            CFStringTransform((__bridge CFMutableStringRef)str, NULL, kCFStringTransformMandarinLatin, NO);
            CFStringTransform((__bridge CFMutableStringRef)str, NULL, kCFStringTransformStripCombiningMarks, NO);
            NSMutableString *full = [NSMutableString string], *abbr = [NSMutableString string];
            for (NSString *part in [str.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) {
                if (!part.length) continue;
                [full appendString:part];
                [abbr appendString:[part substringWithRange:[part rangeOfComposedCharacterSequenceAtIndex:0]]];
            }
            keys = @[full,abbr];
        }
        [cache setObject:keys forKey:[name copy]];
    }
    if (!keys.count) return NO;
    NSString *q = [[query.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    return q.length && ([keys[0] hasPrefix:q] || [keys[1] hasPrefix:q]);
}
