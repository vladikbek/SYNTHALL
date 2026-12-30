#pragma once
#import <Cocoa/Cocoa.h>

typedef void (^SAResponse)(NSDictionary* result);
NSURL* SAContents(void);
NSURL* SAResource(NSString* name);
NSDictionary* SAReadMedia(NSURL* url);
NSDictionary* SAImageData(NSData* data);
NSDictionary* SAPreview(NSDictionary* patch);
NSString* SAInstallCommand(void);

// Only chat can reuse a helper. One editor owns one private pair of pipes.
@interface SAConversation : NSObject
- (void)invalidate;
@end

@interface SAJob : NSObject
@property (atomic, copy) NSString* stage;
@property (atomic, copy) SAResponse event;
- (BOOL)steer:(NSString*)text identifier:(NSString*)identifier;
+ (instancetype)request:(NSDictionary*)request reply:(SAResponse)reply;
+ (instancetype)request:(NSDictionary*)request
           conversation:(SAConversation*)conversation
                  reply:(SAResponse)reply;
- (void)cancel;
@end

@interface SAMicrophone : NSObject
- (void)start:(BOOL)dictation ready:(void (^)(void))ready reply:(SAResponse)reply;
- (void)finish;
- (void)cancel;
@end
