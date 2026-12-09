// SIMRingtone v0.8 — 拦 AudioServices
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
    if (!c || ![c respondsToSelector:@selector(defaultCenter)]) return @"cc=nil";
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

typedef uint32_t SRSoundID;

static void (*gPlay)(SRSoundID);
static void (*gPlayC)(SRSoundID, void (^)(void));
static void (*gAlert)(SRSoundID);

static void SRPlay(SRSoundID sid) {
    SRLog(@"PlaySystemSound %u | %@", (unsigned)sid, SRInfo());
    gPlay(sid);
}

static void SRPlayC(SRSoundID sid, void (^c)(void)) {
    SRLog(@"PlaySystemSoundWithCompletion %u | %@", (unsigned)sid, SRInfo());
    gPlayC(sid, c);
}

static void SRAlert(SRSoundID sid) {
    SRLog(@"PlayAlertSound %u | %@", (unsigned)sid, SRInfo());
    gAlert(sid);
}

typedef void (*MSHookFunction_t)(void *, void *, void **);

static void *SROpenSubstrate(void) {
    const char *paths[] = {
        "/var/jb/usr/lib/libsubstrate.dylib",
        "/usr/lib/libsubstrate.dylib",
        "/var/jb/usr/lib/libellekit.dylib",
    };
    for (int i = 0; i < 3; i++) {
        void *h = dlopen(paths[i], RTLD_NOW);
        if (h) { SRLog(@"loaded %s", paths[i]); return h; }
    }
    SRLog(@"substrate 加载失败");
    return NULL;
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.8 %@ ===", [[NSProcessInfo processInfo] processName]);
        void *h = SROpenSubstrate();
        if (!h) return;
        MSHookFunction_t hookfunc = (MSHookFunction_t)dlsym(h, "MSHookFunction");
        if (!hookfunc) { SRLog(@"无 MSHookFunction"); return; }
        void *play = dlsym(RTLD_DEFAULT, "AudioServicesPlaySystemSound");
        void *playc = dlsym(RTLD_DEFAULT, "AudioServicesPlaySystemSoundWithCompletion");
        void *alert = dlsym(RTLD_DEFAULT, "AudioServicesPlayAlertSound");
        if (play) hookfunc(play, (void *)SRPlay, (void **)&gPlay);
        if (playc) hookfunc(playc, (void *)SRPlayC, (void **)&gPlayC);
        if (alert) hookfunc(alert, (void *)SRAlert, (void **)&gAlert);
        SRLog(@"hooks play=%p playc=%p alert=%p", play, playc, alert);
    }
}
