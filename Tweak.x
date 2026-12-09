// SIMRingtone v0.2 — 双卡铃声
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
    SRWrite([NSString stringWithFormat:@"[%d %@] %@\n", getpid(),
             [[NSProcessInfo processInfo] processName], m]);
}

static id SRMsg(id o, SEL s) {
    return ((id (*)(id, SEL))objc_msgSend)(o, s);
}
static void SRMsgV(id o, SEL s, id a) {
    ((void (*)(id, SEL, id))objc_msgSend)(o, s, a);
}

static id SRCallCenter(void) {
    Class c = objc_getClass("TUCallCenter");
    if (!c || ![c respondsToSelector:@selector(defaultCenter)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)((id)c, @selector(defaultCenter));
}

static id SRIncomingCall(void) {
    id cc = SRCallCenter();
    if (!cc) return nil;
    NSArray *sels = @[@"incomingCall", @"frontmostCall", @"currentCall"];
    for (NSString *n in sels) {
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

static IMP gOrigAlert;
static id SRAttach(id self, SEL _cmd, id cfg) {
    @autoreleasepool {
        @try {
            id call = SRIncomingCall();
            id type = nil;
            SEL ts = NSSelectorFromString(@"type");
            if ([cfg respondsToSelector:ts]) type = SRMsg(cfg, ts);
            SRLog(@"alert cfg type=%@ call=%@ uuid=%@ name=%@",
                  type, call ? @"YES" : @"nil", SRUUID(call), SRNAME(call));
            NSString *tone = SRTone(call);
            if (tone.length) {
                SEL set = NSSelectorFromString(@"setExternalToneFileURL:");
                if ([cfg respondsToSelector:set]) {
                    SRMsgV(cfg, set, [NSURL fileURLWithPath:tone]);
                    SRLog(@"override -> %@", tone);
                }
            }
        } @catch (NSException *e) {
            SRLog(@"exc %@", e.reason);
        }
    }
    return ((id (*)(id, SEL, id))gOrigAlert)(self, _cmd, cfg);
}

static IMP gOrigPath;
static id SRFilePath(id self, SEL _cmd, id ident) {
    id r = ((id (*)(id, SEL, id))gOrigPath)(self, _cmd, ident);
    @try { SRLog(@"tone %@ -> %@", ident, r); } @catch (NSException *e) {}
    return r;
}

static void SRHook(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getClassMethod(c, sel);
    if (m) { *orig = method_setImplementation(m, imp); return; }
    m = class_getInstanceMethod(c, sel);
    if (m) { *orig = method_setImplementation(m, imp); return; }
    SRLog(@"missing %@", NSStringFromSelector(sel));
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.2 start %@ ===", [[NSProcessInfo processInfo] processName]);
        Class a = objc_getClass("TLAlert");
        if (a) SRHook(a, @selector(alertWithConfiguration:), (IMP)SRAttach, &gOrigAlert);
        Class t = objc_getClass("TLToneManager");
        if (t) SRHook(t, @selector(filePathForToneIdentifier:), (IMP)SRFilePath, &gOrigPath);
    }
}
