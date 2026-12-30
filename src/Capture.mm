// Launched by Launch Services. The DAW does not own the microphone permission.
#import <AVFoundation/AVFoundation.h>
#import <Cocoa/Cocoa.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <poll.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <vector>

namespace {
bool sendAll(int socket, const void* bytes, size_t size) {
    const char* p = static_cast<const char*>(bytes);
    while (size) {
        ssize_t n = send(socket, p, size, 0);
        if (n <= 0) return false;
        size -= n;
        p += n;
    }
    return true;
}

// Dictation is compact PCM. Recording a reference preserves full bandwidth.
NSData* convert(const float* data, uint32_t count, double rate, bool voice) {
    const double target = voice ? 24000 : 48000;
    if (count < rate * .025) return nil;
    AVAudioFormat* src = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:1];
    AVAudioFormat* dest =
        [[AVAudioFormat alloc] initWithCommonFormat:(voice ? AVAudioPCMFormatInt16 : AVAudioPCMFormatFloat32)
                                         sampleRate:target
                                           channels:1
                                        interleaved:YES];
    AVAudioConverter* converter = [[AVAudioConverter alloc] initFromFormat:src toFormat:dest];
    AVAudioPCMBuffer* input = [[AVAudioPCMBuffer alloc] initWithPCMFormat:src frameCapacity:count];
    input.frameLength = count;
    memcpy(input.floatChannelData[0], data, count * sizeof(float));
    AVAudioPCMBuffer* result =
        [[AVAudioPCMBuffer alloc] initWithPCMFormat:dest
                                      frameCapacity:uint32_t(std::ceil(count * target / rate)) + 512];
    __block bool given = false;
    AVAudioConverterOutputStatus status =
        [converter convertToBuffer:result
                             error:nil
                withInputFromBlock:^AVAudioBuffer*(AVAudioPacketCount, AVAudioConverterInputStatus* flag) {
                    if (given) {
                        *flag = AVAudioConverterInputStatus_EndOfStream;
                        return nil;
                    }
                    given = true;
                    *flag = AVAudioConverterInputStatus_HaveData;
                    return input;
                }];
    if (!converter || status == AVAudioConverterOutputStatus_Error || !result.frameLength) return nil;
    if (voice) return [NSData dataWithBytes:result.int16ChannelData[0] length:result.frameLength * 2];
    return [NSData dataWithBytes:result.floatChannelData[0] length:std::min(result.frameLength, 384000u) * 4];
}
} // namespace

@interface SACaptureApp : NSObject <NSApplicationDelegate>
- (instancetype)initWithSocket:(int)fd limit:(int)limit;
@end

@implementation SACaptureApp {
    AVAudioEngine* _engine;
    NSPanel* _panel;
    NSTimer* _timer;
    NSButton* _stop;
    std::vector<float> _input;
    std::atomic<uint32_t> _frames;
    int _fd, _limit;
    double _rate;
    BOOL _ready, _done;
    NSTimeInterval _start;
}
- (instancetype)initWithSocket:(int)fd limit:(int)limit {
    if ((self = [super init])) {
        _fd = fd;
        _limit = limit;
    }
    return self;
}

- (void)finish:(BOOL)save error:(const char*)error {
    if (_done) return;
    _done = YES;
    [_timer invalidate];
    [_panel orderOut:nil];
    if (_engine) {
        [_engine stop];
        [_engine.inputNode removeTapOnBus:0];
    }
    if (save && _ready) {
        NSData* pcm = convert(_input.data(), _frames.load(), _rate, _limit > 8);
        if (pcm.length) sendAll(_fd, pcm.bytes, pcm.length);
    } else if (error)
        sendAll(_fd, error, 1);
    shutdown(_fd, SHUT_RDWR);
    close(_fd);
    [NSApp terminate:nil];
}

- (void)stop:(id)sender {
    [self finish:YES error:nullptr];
}

- (void)tick:(NSTimer*)timer {
    pollfd socket{_fd, POLLIN, 0};
    if (poll(&socket, 1, 0) > 0) {
        char command = 0;
        ssize_t n = recv(_fd, &command, 1, 0);
        [self finish:n == 1 && command == 'S' error:nullptr];
        return;
    }
    if (NSProcessInfo.processInfo.systemUptime - _start > (_ready ? _limit + 2 : 60)) {
        [self finish:_ready error:nullptr];
        return;
    }
    if (!_ready) return;
    uint32_t n = _frames.load();
    if (n >= _input.size()) {
        [self stop:nil];
        return;
    }
    _stop.title = [NSString stringWithFormat:@"Stop  %02d:%02d", int(n / _rate) / 60, int(n / _rate) % 60];
}

- (void)record {
    if (_done) return;
    @try {
#ifdef SYNTHALL_CAPTURE_FIXTURE
        _rate = 48000;
        _input.resize(48000);
        for (int i = 0; i < 48000; ++i)
            _input[i] = .25f * std::sin(i * .0575958653);
        _frames.store(48000);
#else
        _engine = [AVAudioEngine new];
        AVAudioInputNode* input = _engine.inputNode;
        AVAudioFormat* format = [input outputFormatForBus:0];
        _rate = format.sampleRate;
        if (_rate < 8000 || _rate > 384000 || !format.channelCount) {
            _engine = nil;
            [self finish:NO error:"E"];
            return;
        }
        _input.resize(size_t(_limit * _rate));
        float* storage = _input.data();
        uint32_t capacity = uint32_t(_input.size());
        auto* frameCount = &_frames;
        [input installTapOnBus:0
                    bufferSize:1024
                        format:format
                         block:^(AVAudioPCMBuffer* buffer, AVAudioTime*) {
                             if (!buffer.floatChannelData) return;
                             auto offset = frameCount->load(std::memory_order_relaxed);
                             auto size = std::min(buffer.frameLength, capacity - offset);
                             const float* samples = buffer.floatChannelData[0];
                             if (size) memcpy(storage + offset, samples, size * sizeof(float));
                             frameCount->store(offset + size, std::memory_order_release);
                         }];
        [_engine prepare];
        if (![_engine startAndReturnError:nil]) {
            [self finish:NO error:"E"];
            return;
        }
#endif
        _ready = YES;
        _start = NSProcessInfo.processInfo.systemUptime;
        if (!sendAll(_fd, "R", 1)) {
            [self finish:NO error:nullptr];
            return;
        }
#ifndef SYNTHALL_CAPTURE_FIXTURE
        // Visible independently of host windows, including when the editor is hidden.
        NSRect screen = NSScreen.mainScreen.visibleFrame;
        _panel = [[NSPanel alloc]
            initWithContentRect:NSMakeRect(NSMidX(screen) - 120, NSMaxY(screen) - 64, 240, 48)
                      styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                        backing:NSBackingStoreBuffered
                          defer:NO];
        _panel.level = NSFloatingWindowLevel;
        _panel.opaque = NO;
        _panel.backgroundColor = NSColor.clearColor;
        _panel.hidesOnDeactivate = NO;
        _panel.contentView.wantsLayer = YES;
        _panel.contentView.layer.backgroundColor = [NSColor colorWithWhite:.1 alpha:.98].CGColor;
        _panel.contentView.layer.cornerRadius = 18;
        NSTextField* title = [NSTextField labelWithString:@"SYNTHALL"];
        title.frame = NSMakeRect(17, 13, 92, 20);
        title.font = [NSFont boldSystemFontOfSize:13];
        title.textColor = NSColor.whiteColor;
        [_panel.contentView addSubview:title];
        _stop = [NSButton buttonWithTitle:@"Stop  00:00" target:self action:@selector(stop:)];
        _stop.frame = NSMakeRect(105, 8, 124, 32);
        _stop.bezelColor = NSColor.systemRedColor;
        [_panel.contentView addSubview:_stop];
        [_panel orderFrontRegardless];
#endif
    } @catch (NSException*) {
        _engine = nil;
        [self finish:NO error:"E"];
    }
}

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    _start = NSProcessInfo.processInfo.systemUptime;
    _timer = [NSTimer scheduledTimerWithTimeInterval:.05
                                              target:self
                                            selector:@selector(tick:)
                                            userInfo:nil
                                             repeats:YES];
#ifdef SYNTHALL_CAPTURE_FIXTURE
    [self record];
#else
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio
                             completionHandler:^(BOOL granted) {
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                     if (granted)
                                         [self record];
                                     else
                                         [self finish:NO error:"D"];
                                 });
                             }];
#endif
}
@end

int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc != 3 || ![@(argv[1]) hasPrefix:@"/tmp/synthall."] || ![@(argv[1]) hasSuffix:@"/audio"])
            return 2;
        int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        sockaddr_un addr{};
        addr.sun_family = AF_UNIX;
        addr.sun_len = sizeof(addr);
        if (fd < 0 || strlcpy(addr.sun_path, argv[1], sizeof(addr.sun_path)) >= sizeof(addr.sun_path))
            return 3;
        int on = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
        timeval timeout{5, 0};
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
        if (connect(fd, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr))) return 4;
        [NSApplication sharedApplication];
        __attribute__((objc_precise_lifetime)) SACaptureApp* app =
            [[SACaptureApp alloc] initWithSocket:fd limit:strcmp(argv[2], "voice") == 0 ? 60 : 8];
        NSApp.delegate = app;
        [NSApp run];
        (void)app;
        return 0;
    }
}
