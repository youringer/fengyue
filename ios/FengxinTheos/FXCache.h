#import <Foundation/Foundation.h>

#define FX_DATA_CHANGED @"FXDataChanged"

@interface FXCache : NSObject
{
    NSMutableArray *_contacts;
    NSMutableArray *_messages;
}
+ (FXCache *)shared;
- (NSArray *)contacts;
- (void)setContacts:(NSArray *)items;
- (NSArray *)messagesWith:(NSString *)peerQQ;
- (NSArray *)peerQQs;
- (void)addMessages:(NSArray *)msgs;
- (NSInteger)lastId;
- (void)clear;
@end
