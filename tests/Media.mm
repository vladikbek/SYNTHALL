// Exercise the exact decoder used by drag and drop, without opening a DAW.
#import "Bridge.hpp"
#import "State.hpp"
#include <cstdio>
int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc != 2) return 1;
        auto data = synth::encodeJSON(SAReadMedia([NSURL fileURLWithPath:@(argv[1])]));
        if (!data) return 2;
        fwrite(data.bytes, 1, data.length, stdout);
    }
}
