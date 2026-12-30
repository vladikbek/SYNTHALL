#include "Bridge.hpp"
#include "State.hpp"
#include <AudioToolbox/AudioToolbox.h>
#include <ImageIO/ImageIO.h>
#include <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <algorithm>
#include <cmath>
#include <dlfcn.h>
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
    AudioStreamBasicDescription format{24000,
                                       kAudioFormatLinearPCM,
                                       kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                       4 * ch,
                                       1,
                                       4 * ch,
                                       ch,
                                       32,
                                       0};
    status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof(format), &format);
    constexpr int maxFrames = 24000 * 8;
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
    if (status || count < 600) return error(@"Choose a sound lasting at least 25 ms.");
    int n = std::min(maxFrames, count);
    std::vector<int16_t> pcm(n);
    for (int i = 0; i < n; ++i) {
        float x = ch == 1 ? samples[i] : (samples[i * 2] + samples[i * 2 + 1]) * .5f;
        pcm[i] = std::isfinite(x) ? int16_t(std::round(std::clamp(x, -1.f, 1.f) * 32767)) : 0;
    }
    NSData* raw = [NSData dataWithBytes:pcm.data() length:n * sizeof(int16_t)];
    return @{@"pcm" : [raw base64EncodedStringWithOptions:0], @"trimmed" : @(count > maxFrames)};
}

NSDictionary* SAPreview(NSDictionary* patch) {
    auto p = std::make_unique<synth::Program>();
    synth::Values values;
    if (!synth::decode(patch, *p, values)) return error(@"Invalid patch data.");
    auto engine = std::make_unique<synth::Engine>();
    engine->prepare(24000);
    values[synth::Master] = .75;
    engine->load(p.get(), values);
    engine->noteOn(0, 60, .86f, 1);
    std::vector<int16_t> samples(24000 * 3);
    for (int i = 0; i < int(samples.size()); ++i) {
        if (i == 36000) engine->noteOff(0, 60, 1);
        auto s = engine->tick(values);
        samples[i] = int16_t((s.l + s.r) * 16383);
    }
    NSData* raw = [NSData dataWithBytes:samples.data() length:samples.size() * 2];
    return @{@"pcm" : [raw base64EncodedStringWithOptions:0]};
}

@implementation SAJob {
    NSTask* _process;
    BOOL _cancelled;
}
+ (instancetype)request:(NSDictionary*)request reply:(SAResponse)reply {
    SAJob* job = [SAJob new];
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

- (NSDictionary*)run:(NSDictionary*)request {
    if ([request[@"task"] isEqual:@"file"]) return SAReadMedia(request[@"url"]);
    if ([request[@"task"] isEqual:@"capture"]) return SAPreview(request[@"patch"]);
    NSData* json = synth::encodeJSON(request);
    if (!json || json.length > 16 * 1024 * 1024) return error(@"Use fewer or shorter attachments.");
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
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    NSPipe* progress = [NSPipe pipe];
    task.standardError = progress;
    __weak SAJob* weak = self;
    progress.fileHandleForReading.readabilityHandler = ^(NSFileHandle* handle) {
        NSData* part = handle.availableData;
        if (!part.length) {
            handle.readabilityHandler = nil;
            return;
        }
        if (part.length > 4096) return;
        NSString* input = [[NSString alloc] initWithData:part encoding:NSUTF8StringEncoding];
        for (NSString* line in [input componentsSeparatedByString:@"\n"]) {
            if ([@[ @"stage/listen", @"stage/design", @"stage/test", @"stage/compare", @"stage/repair" ]
                    containsObject:line])
                weak.stage = [line substringFromIndex:6];
        }
    };
    @synchronized(self) {
        if (_cancelled) return @{};
        if (![task launchAndReturnError:nil])
            return error(@"Reinstall the full SYNTHALL plug-in to restore its helper.");
        _process = task;
    }
    auto timeout = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                          dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    int seconds = [request[@"task"] isEqual:@"design"]                                           ? 960
                  : ([request[@"task"] isEqual:@"cover"] || [request[@"task"] isEqual:@"login"]) ? 270
                                                                                                 : 90;
    dispatch_source_set_timer(timeout, dispatch_time(DISPATCH_TIME_NOW, int64_t(seconds) * NSEC_PER_SEC),
                              DISPATCH_TIME_FOREVER, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timeout, ^{
        if (task.running) [task terminate];
    });
    dispatch_resume(timeout);
    NSData* response = nil;
    @try {
        [input.fileHandleForWriting writeData:json error:nil];
        [input.fileHandleForWriting closeAndReturnError:nil];
        response = [output.fileHandleForReading readDataToEndOfFileAndReturnError:nil];
        [task waitUntilExit];
    } @catch (NSException* ex) {
        if (task.running) [task terminate];
    }
    progress.fileHandleForReading.readabilityHandler = nil;
    dispatch_source_cancel(timeout);
    @synchronized(self) {
        _process = nil;
    }
    NSDictionary* result = synth::parseJSON(response);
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
