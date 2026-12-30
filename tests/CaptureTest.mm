#include "Bridge.hpp"
#include <cmath>

NSURL* SAContents() {
    return [NSBundle.mainBundle.executableURL URLByDeletingLastPathComponent];
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        [NSApp finishLaunching];
        SAMicrophone* mic = [SAMicrophone new];
        __block bool ready = false;
        __block NSDictionary* response = nil;
        [mic start:NO
            ready:^{
                ready = true;
            }
            reply:^(NSDictionary* r) {
                response = r;
            }];
        NSDate* until = [NSDate dateWithTimeIntervalSinceNow:23];
        while (!response && until.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
        if (response[@"error"]) fprintf(stderr, "%s\n", [response[@"error"] UTF8String]);
        if (!response || !response[@"pcm"]) return 2;
        NSData* data = [[NSData alloc] initWithBase64EncodedString:response[@"pcm"] options:0];
        auto pcm = static_cast<const int16_t*>(data.bytes);
        double sum = 0;
        for (size_t i = 0; i < data.length / 2; ++i)
            sum += double(pcm[i]) * pcm[i];
        double rms = sqrt(sum / (data.length / 2)) / 32768;
        printf("Recorder fixture, ready %d, frames %zu, RMS %.5f\n", ready, data.length / 2, rms);
        return ready && data.length == 48000 && std::abs(rms - .17678) < .005 ? 0 : 3;
    }
}
