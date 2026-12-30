#include "Bridge.hpp"
#include "State.hpp"
#include <AudioToolbox/AudioToolbox.h>
#include <ImageIO/ImageIO.h>
#include <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <algorithm>
#include <cmath>
#include <dlfcn.h>
#include <fcntl.h>
#include <memory>

NSURL* SAContents() {
    Dl_info info{};
    if (!dladdr(reinterpret_cast<void*>(&SAContents), &info) || !info.dli_fname) return nil;
    auto* executable = [NSURL fileURLWithFileSystemRepresentation:info.dli_fname
                                                      isDirectory:NO
                                                    relativeToURL:nil];
    return executable.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
}

NSURL* SAResource(NSString* name) {
    return [[SAContents() URLByAppendingPathComponent:@"Resources"] URLByAppendingPathComponent:name];
}

NSString* SAInstallCommand() {
    return @"curl -fsSL https://chatgpt.com/codex/install.sh | sh";
}

namespace {
NSDictionary* error(NSString* message) {
    return @{@"error" : message};
}

NSDictionary* image(CGImageSourceRef source) {
    if (!source) return error(@"Choose a PNG, JPEG or HEIC image.");
    NSDictionary* opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @1200
    };
    CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(source);
    if (!thumb) return error(@"This image could not be decoded.");
    NSMutableData* encoded = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)encoded,
                                                                  CFSTR("public.jpeg"), 1, nullptr);
    NSDictionary* props = @{(id)kCGImageDestinationLossyCompressionQuality : @.86};
    if (dest) CGImageDestinationAddImage(dest, thumb, (__bridge CFDictionaryRef)props);
    bool done = dest && CGImageDestinationFinalize(dest);
    CGImageRelease(thumb);
    if (dest) CFRelease(dest);
    if (!done || encoded.length > 1600000) return error(@"Choose a smaller image.");
    return @{@"image" : [encoded base64EncodedStringWithOptions:0]};
}
} // namespace

NSDictionary* SAImageData(NSData* data) {
    if (!data || data.length > 32 * 1024 * 1024) return error(@"Choose an image under 32 MB.");
    return image(CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr));
}

NSDictionary* SAReadMedia(NSURL* url) {
    if (!url.isFileURL) return error(@"Choose an audio file or image on this Mac.");
    NSNumber* regular = nil;
    [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
    if (!regular.boolValue) return error(@"Drop a file, or bounce a single note from a synth.");
    NSString* ext = url.pathExtension.lowercaseString;
    if ([ext isEqual:@"synthall"]) {
        NSNumber* bytes = nil;
        [url getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
        if (bytes.unsignedLongLongValue > synth::maxBytes) return error(@"This patch is too large.");
        NSDictionary* patch = synth::parseJSON([NSData dataWithContentsOfURL:url]);
        return patch ? @{@"patch" : patch} : error(@"This SYNTHALL file could not be opened.");
    }
    if ([[UTType typeWithFilenameExtension:ext] conformsToType:UTTypeImage])
        return image(CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr));
    ExtAudioFileRef file = nullptr;
    if (ExtAudioFileOpenURL((__bridge CFURLRef)url, &file) || !file)
        return error(@"Use audio, an image or a SYNTHALL patch. Bounce plug-ins to one note first.");
    AudioStreamBasicDescription source{};
    UInt32 size = sizeof(source);
    OSStatus status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source);
    if (status || !source.mChannelsPerFrame || source.mChannelsPerFrame > 2) {
        ExtAudioFileDispose(file);
        return error(@"Choose a mono or stereo recording.");
    }
    UInt32 ch = source.mChannelsPerFrame;
    const int sampleRate = source.mSampleRate == 44100 ? 44100 : 48000;
    AudioStreamBasicDescription format{double(sampleRate),
                                       kAudioFormatLinearPCM,
                                       kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                       4 * ch,
                                       1,
                                       4 * ch,
                                       ch,
                                       32,
                                       0};
    status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof(format), &format);
    const int maxFrames = sampleRate * 8;
    std::vector<float> samples((maxFrames + 1) * ch);
    int count = 0;
    while (!status && count <= maxFrames) {
        UInt32 frames = std::min(4096, maxFrames + 1 - count);
        AudioBufferList list{1, {{ch, frames * ch * 4, samples.data() + count * ch}}};
        status = ExtAudioFileRead(file, &frames, &list);
        count += int(frames);
        if (!frames) break;
    }
    ExtAudioFileDispose(file);
    if (status || count < (sampleRate + 39) / 40) return error(@"Choose a sound lasting at least 25 ms.");
    int n = std::min(maxFrames, count);
    for (size_t i = 0; i < size_t(n) * ch; ++i)
        if (!std::isfinite(samples[i])) samples[i] = 0;
    NSData* raw = [NSData dataWithBytes:samples.data() length:size_t(n) * ch * sizeof(float)];
    return @{
        @"full" : [raw base64EncodedStringWithOptions:0],
        @"channels" : @(ch),
        @"rate" : @(sampleRate),
        @"hint" : url.lastPathComponent.stringByDeletingPathExtension,
        @"trimmed" : @(count > maxFrames)
    };
}

NSDictionary* SAPreview(NSDictionary* patch) {
    auto p = std::make_unique<synth::Program>();
    synth::Values values;
    if (!synth::decode(patch, *p, values)) return error(@"Invalid patch data.");
    auto engine = std::make_unique<synth::Engine>();
    engine->prepare(48000);
    values[synth::Master] = .75;
    engine->load(p.get(), values);
    engine->noteOn(0, 60, .86f, 1);
    std::vector<float> samples(48000 * 3 * 2);
    for (int i = 0; i < 48000 * 3; ++i) {
        if (i == 72000) engine->noteOff(0, 60, 1);
        auto pair = engine->tick(values);
        samples[i * 2] = pair.l;
        samples[i * 2 + 1] = pair.r;
    }
    NSData* raw = [NSData dataWithBytes:samples.data() length:samples.size() * sizeof(float)];
    return @{@"full" : [raw base64EncodedStringWithOptions:0], @"channels" : @2};
}

@implementation SAConversation {
    NSTask* _idle;
    double _savedAt;
    BOOL _retired;
}
- (NSTask*)checkout {
    @synchronized(self) {
        NSTask* task = _idle;
        _idle = nil;
        // The helper exits by itself after 15 minutes. Retire it a minute
        // earlier here to avoid racing an idle timeout during a large write.
        if (task.running && NSProcessInfo.processInfo.systemUptime - _savedAt < 840) return task;
        if (task) [[task.standardInput fileHandleForWriting] closeAndReturnError:nil];
        return nil;
    }
}
- (void)save:(NSTask*)task {
    @synchronized(self) {
        if (_retired) {
            [[task.standardInput fileHandleForWriting] closeAndReturnError:nil];
            return;
        }
        _idle = task;
        _savedAt = NSProcessInfo.processInfo.systemUptime;
    }
}
- (void)invalidate {
    @synchronized(self) {
        _retired = YES;
        if (_idle) [[_idle.standardInput fileHandleForWriting] closeAndReturnError:nil];
        _idle = nil;
    }
}
- (void)dealloc {
    // EOF releases the ephemeral Codex conversation. Never wait on the UI.
    if (_idle) [[_idle.standardInput fileHandleForWriting] closeAndReturnError:nil];
}
@end

@implementation SAJob {
    NSTask* _process;
    SAConversation* _conversation;
    BOOL _cancelled, _closed;
    NSFileHandle* _writer;
    dispatch_queue_t _outgoing;
    NSMutableArray<NSData*>* _queued;
}
+ (instancetype)request:(NSDictionary*)request reply:(SAResponse)reply {
    return [self request:request conversation:nil reply:reply];
}
+ (instancetype)request:(NSDictionary*)request
           conversation:(SAConversation*)conversation
                  reply:(SAResponse)reply {
    SAJob* job = [SAJob new];
    job->_conversation = conversation;
    if ([request[@"stream"] boolValue]) {
        job->_outgoing = dispatch_queue_create("audio.synthall.chat.write", DISPATCH_QUEUE_SERIAL);
        job->_queued = [NSMutableArray array];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSDictionary* output = [job run:request];
            dispatch_async(dispatch_get_main_queue(), ^{
                @synchronized(job) {
                    if (job->_cancelled) return;
                }
                reply(output);
            });
        }
    });
    return job;
}

- (void)write:(NSData*)data {
    NSFileHandle* output = _writer;
    dispatch_async(_outgoing, ^{
        @try {
            [output writeData:data error:nil];
        } @catch (NSException*) {
        }
    });
}
- (BOOL)steer:(NSString*)text identifier:(NSString*)identifier {
    if (!_outgoing || !text.length || text.length > 4000 || !identifier.length) return NO;
    NSMutableData* data = [synth::encodeJSON(@{@"id" : identifier, @"text" : text}) mutableCopy];
    [data appendBytes:"\n" length:1];
    @synchronized(self) {
        if (_closed || _cancelled || !data.length) return NO;
        if (_writer)
            [self write:data];
        else
            [_queued addObject:data];
    }
    return YES;
}
- (void)eventLine:(NSData*)packet {
    if (packet.length > 4096) return;
    NSString* line = [[NSString alloc] initWithData:packet encoding:NSUTF8StringEncoding];
    if ([@[ @"stage/listen", @"stage/design", @"stage/test", @"stage/compare", @"stage/repair" ]
            containsObject:line]) {
        self.stage = [line substringFromIndex:6];
        return;
    }
    if (![line hasPrefix:@"event/"]) return;
    NSDictionary* event = synth::parseJSON([packet subdataWithRange:NSMakeRange(6, packet.length - 6)]);
    if (![@[ @"received", @"art" ] containsObject:event[@"type"]]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        SAResponse handler = self.event;
        @synchronized(self) {
            if (self->_cancelled) return;
        }
        if (handler) handler(event);
    });
}
- (NSData*)receive:(NSFileHandle*)source {
    // Progress, receipts and a single final JSON object are ordered on
    // one pipe. Scan each byte once even for a large spectral instrument.
    NSMutableData* pending = [NSMutableData data];
    for (;;) {
        @autoreleasepool {
            NSData* part = source.availableData;
            if (!part.length) return nil;
            const char* start = static_cast<const char*>(part.bytes);
            const char* end = start + part.length;
            while (start < end) {
                const char* nl = static_cast<const char*>(memchr(start, '\n', end - start));
                [pending appendBytes:start length:(nl ? nl : end) - start];
                if (pending.length > synth::maxBytes + 65536) return nil;
                if (!nl) break;
                if (pending.length && static_cast<const char*>(pending.bytes)[0] == '{') return pending;
                [self eventLine:pending];
                [pending setLength:0];
                start = nl + 1;
            }
        }
    }
}
- (NSTask*)helper {
    NSTask* task = [NSTask new];
    task.executableURL = [SAContents() URLByAppendingPathComponent:@"Helpers/synthall-worker"];
    task.currentDirectoryURL = [NSURL fileURLWithPath:@"/"];
    NSMutableDictionary* env = [NSMutableDictionary dictionaryWithDictionary:@{
        @"HOME" : NSHomeDirectory(),
        @"LANG" : @"en_US.UTF-8",
        @"PATH" : @"/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
    }];
    for (NSString* key in @[ @"USER", @"TMPDIR", @"LOGNAME", @"CODEX_HOME" ]) {
        NSString* value = NSProcessInfo.processInfo.environment[key];
        if (value.length) env[key] = value;
    }
    task.environment = env;
    task.standardInput = [NSPipe pipe];
    task.standardOutput = [NSPipe pipe];
    task.standardError = _conversation ? NSFileHandle.fileHandleWithNullDevice : (id)[NSPipe pipe];
    return task;
}
- (NSDictionary*)run:(NSDictionary*)request {
    if ([request[@"task"] isEqual:@"file"]) return SAReadMedia(request[@"url"]);
    if ([request[@"task"] isEqual:@"capture"]) return SAPreview(request[@"patch"]);
    NSData* json = synth::encodeJSON(request);
    if (!json || json.length > 96 * 1024 * 1024) return error(@"Use fewer or shorter attachments.");
    NSTask* task = [_conversation checkout];
    bool launch = !task;
    if (!task) task = [self helper];
    NSPipe *input = task.standardInput, *output = task.standardOutput;
    @synchronized(self) {
        if (_cancelled) {
            if (!launch) [input.fileHandleForWriting closeAndReturnError:nil];
            return @{};
        }
        if (launch && ![task launchAndReturnError:nil])
            return error(@"Reinstall the full SYNTHALL plug-in to restore its helper.");
        _process = task;
    }
    dispatch_group_t reader = dispatch_group_create();
    if (!_conversation)
        dispatch_group_async(reader, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSPipe* progress = task.standardError;
            NSMutableData* pending = [NSMutableData data];
            for (;;)
                @autoreleasepool {
                    NSData* bytes = progress.fileHandleForReading.availableData;
                    if (!bytes.length) break;
                    [pending appendData:bytes];
                    while (pending.length) {
                        const char* first = static_cast<const char*>(pending.bytes);
                        const char* end = static_cast<const char*>(memchr(first, '\n', pending.length));
                        if (!end) break;
                        NSUInteger n = end - first;
                        [self eventLine:[pending subdataWithRange:NSMakeRange(0, n)]];
                        [pending replaceBytesInRange:NSMakeRange(0, n + 1) withBytes:nullptr length:0];
                    }
                    if (pending.length > 4096) [pending setLength:0];
                }
        });
    auto timeout = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                          dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    int seconds = [request[@"task"] isEqual:@"design"]                                           ? 960
                  : ([request[@"task"] isEqual:@"cover"] || [request[@"task"] isEqual:@"login"]) ? 270
                                                                                                 : 90;
    dispatch_source_set_timer(timeout, dispatch_time(DISPATCH_TIME_NOW, int64_t(seconds) * NSEC_PER_SEC),
                              DISPATCH_TIME_FOREVER, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timeout, ^{
        @synchronized(self) {
            if (self->_process == task && task.running) [task terminate];
        }
    });
    dispatch_resume(timeout);
    NSData* response = nil;
    @try {
        NSFileHandle* writer = input.fileHandleForWriting;
        fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1);
        if (![writer writeData:json error:nil]) {
            if (task.running) [task terminate];
        }
        if (_outgoing) {
            [writer writeData:[NSData dataWithBytes:"\n" length:1] error:nil];
            @synchronized(self) {
                _writer = writer;
                for (NSData* item in _queued)
                    [self write:item];
                [_queued removeAllObjects];
            }
        } else
            [writer closeAndReturnError:nil];
        if (_conversation) {
            response = [self receive:output.fileHandleForReading];
        } else {
            response = [output.fileHandleForReading readDataToEndOfFileAndReturnError:nil];
            [task waitUntilExit];
        }
    } @catch (NSException* ex) {
        if (task.running) [task terminate];
    } @
    synchronized(self) {
        _closed = YES;
        if (_writer) {
            NSFileHandle* writer = _writer;
            if (!_conversation)
                dispatch_async(_outgoing, ^{
                    [writer closeAndReturnError:nil];
                });
            _writer = nil;
        }
    }
    dispatch_group_wait(reader, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
    dispatch_source_cancel(timeout);
    if (_conversation)
        dispatch_sync(_outgoing, ^{
                      });
    NSDictionary* result = synth::parseJSON(response);
    @synchronized(self) {
        _process = nil;
        if (_conversation) {
            if (!_cancelled && result && !result[@"error"] && task.running)
                [_conversation save:task];
            else
                [input.fileHandleForWriting closeAndReturnError:nil];
        }
    }
    if (!result) return error(@"The sound designer stopped. Your instrument is unchanged.");
    return result;
}

- (void)cancel {
    @synchronized(self) {
        _cancelled = YES;
        if (_process.running) [_process terminate];
    }
}
@end
