#pragma once
#import <Cocoa/Cocoa.h>

@interface SALibrary : NSView <NSTextFieldDelegate>
@property (nonatomic, copy) void (^closePanel)(void);
@property (nonatomic, copy) void (^selectPatch)(NSDictionary*);
@property (nonatomic, copy) void (^didSave)(NSString*, NSURL*);
- (instancetype)initWithPatch:(NSDictionary*)patch factory:(NSArray*)factory save:(BOOL)save;
+ (void)addArt:(NSString*)image toFile:(NSURL*)url matching:(NSString*)source;
- (void)focus;
@end
