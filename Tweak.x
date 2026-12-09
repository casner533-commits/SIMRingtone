// SIMRingtone v0.10 — 三条路同时挂
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>

#define LOG_PATH "/tmp/SIMRingtone.log"

static void SRWrite(NSString *s) {
    int fd = open(LOG_PATH, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) return;
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    write(fd, d.bytes, d.length);
    close(fd);
}

static void SRLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    SRWrite([NSString stringWithFormat:@"[%@] %@\n",
             [[NSProcessInfo processInfo] processName], m]);
}

static id SRMsg(id o, SEL s) { return ((id (*)(id, SEL))objc_msgSend)(o, s); }

static NSString *SRInfo(void) {
    Class c = objc_getClass("TUCallCenter");
    if (!c) return @"cc=nil";
    id cc = ((id (*)(id, SEL))objc_msgSend)((id)c, @selector(defaultCenter));
    if (!cc) return @"cc=nil";
    id call = nil;
    for (NSString *n in @[@"incomingCall", @"frontmostCall", @"currentCall"]) {
        SEL s = NSSelectorFromString(n);
        if ([cc respondsToSelector:s]) { call = SRMsg(cc, s); if (call) break; }
    }
    if (!call) return @"call=nil";
    NSString *u = nil, *nm = nil;
    SEL us = NSSelectorFromString(@"localSenderIdentityUUID");
    if ([call respondsToSelector:us]) { id v = SRMsg(call, us); u = v ? [v description] : nil; }
    SEL ss = NSSelectorFromString(@"localSenderIdentity");
    if ([call respondsToSelector:ss]) {
        id si = SRMsg(call, ss);
        if (si) { SEL ns = NSSelectorFromString(@"localizedName"); if ([si respondsToSelector:ns]) { id v = SRMsg(si, ns); nm = v ? [v description] : nil; } }
    }
    return [NSString stringWithFormat:@"uuid=%@ name=%@", u, nm];
}

typedef void (*MSHookFunction_t)(void *, void *, void **);

static IMP gURL, gData, gSetURL;
static void (*gPlay)(uint32_t), (*gPlayC)(uint32_t, void (^)(void));

static id SRPlayerURL(id self, SEL _cmd, id url, NSError **err) {
    SRLog(@"AVAudioPlayer URL=%@ | %@", url, SRInfo());
    return ((id (*)(id, SEL, id, NSError **))gURL)(self, _cmd, url, err);
}
static id SRPlayerData(id self, SEL _cmd, id data, NSError **err) {
    SRLog(@"AVAudioPlayer DATA=%lu | %@", (unsigned long)[data length], SRInfo());
    return ((id (*)(id, SEL, id, NSError **))gData)(self, _cmd, data, err);
}
static void SRSetURL(id self, SEL _cmd, id url) {
    SRLog(@"TUCallProvider setRingtoneSoundURL=%@ | %@", url, SRInfo());
    ((void (*)(id, SEL, id))gSetURL)(self, _cmd, url);
}
static void SRPlay(uint32_t sid) {
    SRLog(@"SystemSound %u | %@", sid, SRInfo());
    gPlay(sid);
}
static void SRPlayC(uint32_t sid, void (^c)(void)) {
    SRLog(@"SystemSoundC %u | %@", sid, SRInfo());
    gPlayC(sid, c);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.10 %@ ===", [[NSProcessInfo processInfo] processName]);
        void *h = dlopen("/var/jb/usr/lib/libsubstrate.dylib", RTLD_NOW);
        if (!h) { SRLog(@"substrate 加载失败"); return; }
        MSHookFunction_t hookfunc = (MSHookFunction_t)dlsym(h, "MSHookFunction");
        if (!hookfunc) { SRLog(@"无 MSHookFunction"); return; }

        Class p = objc_getClass("AVAudioPlayer");
        if (p) {
            Method m1 = class_getInstanceMethod(p, NSSelectorFromString(@"initWithContentsOfURL:error:"));
            if (m1) hookfunc((void *)method_getImplementation(m1), (void *)SRPlayerURL, (void **)&gURL);
            Method m2 = class_getInstanceMethod(p, NSSelectorFromString(@"initWithData:error:"));
            if (m2) hookfunc((void *)method_getImplementation(m2), (void *)SRPlayerData, (void **)&gData);
            SRLog(@"AVAudioPlayer hooks %d %d", m1 != NULL, m2 != NULL);
        } else SRLog(@"无 AVAudioPlayer");

        Class prov = objc_getClass("TUCallProvider");
        if (prov) {
            Method m = class_getInstanceMethod(prov, NSSelectorFromString(@"setRingtoneSoundURL:"));
            if (m) { hookfunc((void *)method_getImplementation(m), (void *)SRSetURL, (void **)&gSetURL); SRLog(@"provider hook ok"); }
        }

        void *play = dlsym(RTLD_DEFAULT, "AudioServicesPlaySystemSound");
        void *playc = dlsym(RTLD_DEFAULT, "AudioServicesPlaySystemSoundWithCompletion");
        if (play) hookfunc(play, (void *)SRPlay, (void **)&gPlay);
        if (playc) hookfunc(playc, (void *)SRPlayC, (void **)&gPlayC);
        SRLog(@"SystemSound hooks %p %p", play, playc);
    }
}
