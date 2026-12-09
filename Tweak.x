// SIMRingtone v0.7 — 定位铃声播放链
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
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

static void SRHook(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) m = class_getClassMethod(c, sel);
    if (!m) { SRLog(@"missing %@", NSStringFromSelector(sel)); return; }
    *orig = method_setImplementation(m, imp);
}

static IMP gA, gB, gC, gD, gE, gF;

static void SRPlayAlert(id self, SEL _cmd, id alert, id h) {
    SRLog(@"playAlert %@ | %@", [self class], SRInfo());
    ((void (*)(id, SEL, id, id))gA)(self, _cmd, alert, h);
}
static void SRPlayAlert2(id self, SEL _cmd, id alert, id h) {
    SRLog(@"queue playAlert | %@", SRInfo());
    ((void (*)(id, SEL, id, id))gB)(self, _cmd, alert, h);
}
static void SRPlayToneAlert(id self, SEL _cmd, id alert) {
    SRLog(@"SB _playToneAlert | %@", SRInfo());
    ((void (*)(id, SEL, id))gC)(self, _cmd, alert);
}
static unsigned int SRSoundID1(id self, SEL _cmd, long long t) {
    unsigned int r = ((unsigned int (*)(id, SEL, long long))gD)(self, _cmd, t);
    SRLog(@"toneSoundID(%lld)=%u | %@", t, r, SRInfo());
    return r;
}
static id SRSoundFor(id self, SEL _cmd, id ident) {
    id r = ((id (*)(id, SEL, id))gE)(self, _cmd, ident);
    SRLog(@"_soundFor(%@)=%@ | %@", ident, r, SRInfo());
    return r;
}
static id SRFilePath(id self, SEL _cmd, id ident) {
    id r = ((id (*)(id, SEL, id))gF)(self, _cmd, ident);
    SRLog(@"filePath(%@)=%@ | %@", ident, r, SRInfo());
    return r;
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.7 %@ ===", [[NSProcessInfo processInfo] processName]);
        Class ac = objc_getClass("TLAlertController");
        if (ac) SRHook(ac, NSSelectorFromString(@"playAlert:withCompletionHandler:"), (IMP)SRPlayAlert, &gA);
        Class qp = objc_getClass("TLAlertQueuePlayerController");
        if (qp) SRHook(qp, NSSelectorFromString(@"playAlert:withCompletionHandler:"), (IMP)SRPlayAlert2, &gB);
        Class sb = objc_getClass("SBSoundController");
        if (sb) SRHook(sb, NSSelectorFromString(@"_playToneAlert:"), (IMP)SRPlayToneAlert, &gC);
        Class tm = objc_getClass("TLToneManager");
        if (tm) {
            SRHook(tm, NSSelectorFromString(@"currentToneSoundIDForAlertType:"), (IMP)SRSoundID1, &gD);
            SRHook(tm, NSSelectorFromString(@"_soundForToneIdentifier:"), (IMP)SRSoundFor, &gE);
            SRHook(tm, NSSelectorFromString(@"filePathForToneIdentifier:"), (IMP)SRFilePath, &gF);
        }
    }
}
