#pragma once
#import <Cocoa/Cocoa.h>

typedef void (^SAResponse)(NSDictionary* result);
NSURL* SAContents(void);
NSURL* SAResource(NSString* name);
NSDictionary* SAReadMedia(NSURL* url);
NSDictionary* SAImageData(NSData* data);
NSDictionary* SAPreview(NSDictionary* patch);
NSString* SAInstallCommand(void);

@interface SAJob : NSObject
@property (atomic, copy) NSString* stage;
+ (instancetype)request:(NSDictionary*)request reply:(SAResponse)reply;
- (void)cancel;
@end

@interface SAMicrophone : NSObject
- (void)start:(BOOL)dictation ready:(void (^)(void))ready reply:(SAResponse)reply;
- (void)finish;
- (void)cancel;
@end
