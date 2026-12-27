#import <Foundation/Foundation.h>

@interface LPLayoutTransfer : NSObject
+ (NSString *)database;
+ (NSString *)systemDatabase;
+ (NSString *)backup;
+ (BOOL)exportDatabase:(NSString *)source to:(NSString *)destination error:(NSError **)error;
+ (NSArray *)readLayout:(NSString *)path error:(NSError **)error;
+ (NSUInteger)apply:(NSArray *)rows database:(NSString *)path capacity:(NSUInteger)capacity error:(NSError **)error;
@end
