// SIMRingtone v0.5 — 定位铃声播放入口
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

static id SRIncomingCall(void) {
    Class c = objc_getClass("TUCallCenter");
    if (!c || ![c respondsToSelector:@selector(defaultCenter)]) return nil;
    id cc = ((id (*)(id, SEL))objc_msgSend)((id)c, @selector(defaultCenter));
    if (!cc) return nil;
    for (NSString *n in @[@"incomingCall", @"frontmostCall", @"currentCall"]) {
        SEL s = NSSelectorFromString(n);
        if ([cc respondsToSelector:s]) {
            id v = SRMsg(cc, s);
            if (v) return v;
        }
    }
    return nil;
}

static NSString *SRInfo(void) {
    id call = SRIncomingCall();
    if (!call) return @"call=nil";
    NSString *u = nil, *n = nil;
    SEL us = NSSelectorFromString(@"localSenderIdentityUUID");
    if ([call respondsToSelector:us]) { id v = SRMsg(call, us); u = v ? [v description] : nil; }
    SEL ss = NSSelectorFromString(@"localSenderIdentity");
    if ([call respondsToSelector:ss]) {
        id si = SRMsg(call, ss);
        if (si) {
            SEL ns = NSSelectorFromString(@"localizedName");
            if ([si respondsToSelector:ns]) { id v = SRMsg(si, ns); n = v ? [v description] : nil; }
        }
    }
    return [NSString stringWithFormat:@"uuid=%@ name=%@", u, n];
}

static void SRHook(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) m = class_getClassMethod(c, sel);
    if (!m) { SRLog(@"missing %@", NSStringFromSelector(sel)); return; }
    *orig = method_setImplementation(m, imp);
}

static IMP gSoundID;
static unsigned int SRSoundID(id self, SEL _cmd, id ident) {
    unsigned int r = ((unsigned int (*)(id, SEL, id))gSoundID)(self, _cmd, ident);
    SRLog(@"TL soundID(%@)=%u | %@", ident, r, SRInfo());
    return r;
}

static IMP gCopyPath;
static id SRCopyPath(id self, SEL _cmd, id ident) {
    id r = ((id (*)(id, SEL, id))gCopyPath)(self, _cmd, ident);
    SRLog(@"TL copyPath(%@)=%@ | %@", ident, r, SRInfo());
    return r;
}

static IMP gPlayType;
static void SRPlayType(id self, SEL _cmd, long long type) {
    SRLog(@"TLAlert playAlertForType(%lld) | %@", type, SRInfo());
    ((void (*)(id, SEL, long long))gPlayType)(self, _cmd, type);
}

static IMP gPlayHandler;
static void SRPlayHandler(id self, SEL _cmd, id h) {
    SRLog(@"TLAlert playWithCompletionHandler | %@", SRInfo());
    ((void (*)(id, SEL, id))gPlayHandler)(self, _cmd, h);
}

static IMP gPlayAlert2;
static void SRPlayAlert2(id self, SEL _cmd, id alert, id h) {
    SRLog(@"TLASC playAlert | %@", SRInfo());
    ((void (*)(id, SEL, id, id))gPlayAlert2)(self, _cmd, alert, h);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.5 %@ ===", [[NSProcessInfo processInfo] processName]);
        Class tm = objc_getClass("TLToneManager");
        if (tm) {
            SRHook(tm, NSSelectorFromString(@"soundIDForToneIdentifier:"), (IMP)SRSoundID, &gSoundID);
            SRHook(tm, NSSelectorFromString(@"copyPathOfRingtoneWithIdentifier:"), (IMP)SRCopyPath, &gCopyPath);
        } else SRLog(@"no TLToneManager");
        Class ta = objc_getClass("TLAlert");
        if (ta) {
            SRHook(ta, NSSelectorFromString(@"playAlertForType:"), (IMP)SRPlayType, &gPlayType);
            SRHook(ta, NSSelectorFromString(@"playWithCompletionHandler:"), (IMP)SRPlayHandler, &gPlayHandler);
        } else SRLog(@"no TLAlert");
        Class sc = objc_getClass("TLAlertSystemSoundController");
        if (sc) {
            SRHook(sc, NSSelectorFromString(@"playAlert:withCompletionHandler:"), (IMP)SRPlayAlert2, &gPlayAlert2);
        } else SRLog(@"no TLAlertSystemSoundController");
    }
}
