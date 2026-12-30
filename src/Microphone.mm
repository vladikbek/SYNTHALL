#include "Bridge.hpp"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <poll.h>
#include <atomic>

// A private one-use socket transfers mono PCM directly to the editor.
// Recording stops if the editor is dismissed or the host disappears.
@implementation SAMicrophone {
    std::atomic<char> _action;
    std::atomic<bool> _failed;
    std::atomic<pid_t> _pid;
}

- (void)finish {
    _action.store('S');
}
- (void)cancel {
    _action.store('C');
}

- (void)start:(BOOL)dictation ready:(void (^)(void))ready reply:(SAResponse)reply {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSDictionary* result = [self capture:dictation ready:ready];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self->_action.load() != 'C') reply(result);
            });
        }
    });
}

- (NSDictionary*)capture:(BOOL)voice ready:(void (^)(void))ready {
    NSDictionary* unavailable =
        @{@"error" : @"Could not start SYNTHALL Capture. Check your microphone input."};
    char dir[] = "/tmp/synthall.XXXXXXXX";
    if (!mkdtemp(dir)) return unavailable;
    sockaddr_un addr{};
    addr.sun_len = sizeof(addr);
    addr.sun_family = AF_UNIX;
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s/audio", dir);
    int server = socket(AF_UNIX, SOCK_STREAM, 0), peer = -1;
    if (server >= 0 && !bind(server, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr)) &&
        !listen(server, 1)) {
        NSString* name = @(addr.sun_path);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_action.load() == 'C') return;
            NSURL* url = [SAContents() URLByAppendingPathComponent:@"Helpers/SYNTHALL Capture.app"];
            NSWorkspaceOpenConfiguration* cfg = NSWorkspaceOpenConfiguration.configuration;
            cfg.createsNewApplicationInstance = YES;
            cfg.activates = NO;
            cfg.addsToRecentItems = NO;
            cfg.arguments = @[ name, voice ? @"voice" : @"audio" ];
            [NSWorkspace.sharedWorkspace openApplicationAtURL:url
                                                configuration:cfg
                                            completionHandler:^(NSRunningApplication* app, NSError* err) {
                                                if (err || !app)
                                                    self->_failed.store(true);
                                                else
                                                    self->_pid.store(app.processIdentifier);
                                            }];
        });
        pollfd acceptor{server, POLLIN, 0};
        for (int i = 0; i < 150 && !_failed.load() && _action.load() != 'C'; ++i) {
            if (_pid.load() && poll(&acceptor, 1, 100) > 0) {
                peer = accept(server, nullptr, nullptr);
                break;
            }
            if (!_pid.load()) usleep(100000);
        }
    }
    if (server >= 0) close(server);
    unlink(addr.sun_path);
    rmdir(dir);
    if (peer < 0) return unavailable;
    int on = 1;
    setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    uid_t uid;
    gid_t gid;
    pid_t pid = 0;
    socklen_t size = sizeof(pid);
    if (getpeereid(peer, &uid, &gid) || uid != getuid() ||
        getsockopt(peer, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) || pid != _pid.load()) {
        close(peer);
        return unavailable;
    }
    NSMutableData* pcm = [NSMutableData data];
    bool sent = false, recording = false, denied = false;
    pollfd input{peer, POLLIN, 0};
    double deadline = NSProcessInfo.processInfo.systemUptime + 65;
    while (NSProcessInfo.processInfo.systemUptime < deadline) {
        if (!sent && _action.load()) {
            char c = _action.load();
            send(peer, &c, 1, 0);
            sent = true;
            if (c == 'C') break;
            deadline = NSProcessInfo.processInfo.systemUptime + 5;
        }
        if (poll(&input, 1, 50) <= 0) continue;
        char data[16384];
        ssize_t n = recv(peer, data, recording ? sizeof(data) : 1, 0);
        if (n <= 0) break;
        if (!recording) {
            if (data[0] != 'R') {
                denied = data[0] == 'D';
                break;
            }
            recording = true;
            deadline = NSProcessInfo.processInfo.systemUptime + (voice ? 65 : 13);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_action.load()) ready();
            });
        } else {
            if (pcm.length + n > 60 * 48000) {
                [pcm setLength:0];
                break;
            }
            [pcm appendBytes:data length:n];
        }
    }
    close(peer);
    if (denied)
        return @{@"error" : @"Allow SYNTHALL Capture in System Settings > Privacy & Security > Microphone."};
    if (!recording) return unavailable;
    if (pcm.length < (voice ? 1200 : 4800) || pcm.length % (voice ? 2 : 4))
        return @{@"error" : @"No sound captured. Try a longer recording."};
    if (!voice) return @{@"full" : [pcm base64EncodedStringWithOptions:0], @"channels" : @1};
    return @{@"pcm" : [pcm base64EncodedStringWithOptions:0]};
}
@end
