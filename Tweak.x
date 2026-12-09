// SIMRingtone v0.3 — 双卡铃声
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <fcntl.h>
#import <unistd.h>

#define LOG_PATH "/tmp/SIMRingtone.log"
#define CFG_PATH @"/var/mobile/Documents/SIMRingtone.plist"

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

static id SRCallCenter(void) {
    Class c = objc_getClass("TUCallCenter");
    if (!c || ![c respondsToSelector:@selector(defaultCenter)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)((id)c, @selector(defaultCenter));
}

static id SRIncomingCall(void) {
    id cc = SRCallCenter();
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

static NSString *SRUUID(id call) {
    SEL s = NSSelectorFromString(@"localSenderIdentityUUID");
    if (!call || ![call respondsToSelector:s]) return nil;
    id v = SRMsg(call, s);
    return v ? [v description] : nil;
}

static NSString *SRNAME(id call) {
    SEL s = NSSelectorFromString(@"localSenderIdentity");
    if (!call || ![call respondsToSelector:s]) return nil;
    id si = SRMsg(call, s);
    if (!si) return nil;
    SEL n = NSSelectorFromString(@"localizedName");
    if (![si respondsToSelector:n]) return nil;
    id v = SRMsg(si, n);
    return v ? [v description] : nil;
}

static NSString *SRTone(id call) {
    NSDictionary *cfg = [NSDictionary dictionaryWithContentsOfFile:CFG_PATH];
    if (![cfg isKindOfClass:[NSDictionary class]]) return nil;
    NSString *u = SRUUID(call), *n = SRNAME(call);
    for (NSString *k in cfg) {
        id v = cfg[k];
        if (![v isKindOfClass:[NSString class]]) continue;
        if ((u && [k isEqualToString:u]) || (n && [k isEqualToString:n])) return v;
    }
    id d = cfg[@"default"];
    return [d isKindOfClass:[NSString class]] ? d : nil;
}

static void SRDump(NSString *cls) {
    Class c = objc_getClass(cls.UTF8String);
    if (!c) { SRLog(@"class %@ 不存在", cls); return; }
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    NSMutableString *s = [NSMutableString string];
    for (unsigned int i = 0; i < n; i++) [s appendFormat:@"%@ ", NSStringFromSelector(method_getName(ms[i]))];
    free(ms);
    SRLog(@"=== %@ (%u) ===\n%@", cls, n, s);
}

static IMP gOrigSetURL;
static void SRSetURL(id self, SEL _cmd, id url) {
    @autoreleasepool {
        id call = SRIncomingCall();
        SRLog(@"PH setRingtoneSoundURL: %@ | call=%@ uuid=%@ name=%@",
              url, call ? @"YES" : @"nil", SRUUID(call), SRNAME(call));
        NSString *tone = SRTone(call);
        if (tone.length) {
            SRLog(@"override -> %@", tone);
            url = [NSURL fileURLWithPath:tone];
        }
        @try { ((void (*)(id, SEL, id))gOrigSetURL)(self, _cmd, url); }
        @catch (NSException *e) { SRLog(@"exc %@", e.reason); }
    }
}

static IMP gOrigPlay;
static id SRPlay(id self, SEL _cmd) {
    id call = SRIncomingCall();
    SRLog(@"PH startRingtone call=%@ uuid=%@ name=%@", call ? @"YES" : @"nil", SRUUID(call), SRNAME(call));
    return ((id (*)(id, SEL))gOrigPlay)(self, _cmd);
}

static void SRHook(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) m = class_getClassMethod(c, sel);
    if (!m) { SRLog(@"missing %@", NSStringFromSelector(sel)); return; }
    *orig = method_setImplementation(m, imp);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        NSString *pn = [[NSProcessInfo processInfo] processName];
        SRLog(@"=== v0.3 %@ ===", pn);
        if ([pn containsString:@"InCallService"]) {
            SRDump(@"PHRingtoneController");
            Class c = objc_getClass("PHRingtoneController");
            if (c) {
                SRHook(c, NSSelectorFromString(@"setRingtoneSoundURL:"), (IMP)SRSetURL, &gOrigSetURL);
                SRHook(c, NSSelectorFromString(@"startRingtone"), (IMP)SRPlay, &gOrigPlay);
            }
        }
    }
}
