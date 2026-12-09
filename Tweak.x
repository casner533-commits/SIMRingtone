// SIMRingtone v0.4 — 双卡铃声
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

static IMP gOrigURL;
static id SRPlayerURL(id self, SEL _cmd, id url, NSError **err) {
    @try {
        id call = SRIncomingCall();
        SRLog(@"AVAudioPlayer URL=%@ call=%@ uuid=%@ name=%@",
              url, call ? @"YES" : @"nil", SRUUID(call), SRNAME(call));
        NSString *tone = SRTone(call);
        if (tone.length) {
            SRLog(@"override -> %@", tone);
            url = [NSURL fileURLWithPath:tone];
        }
    } @catch (NSException *e) { SRLog(@"exc %@", e.reason); }
    return ((id (*)(id, SEL, id, NSError **))gOrigURL)(self, _cmd, url, err);
}

static IMP gOrigData;
static id SRPlayerData(id self, SEL _cmd, id data, NSError **err) {
    @try {
        id call = SRIncomingCall();
        SRLog(@"AVAudioPlayer DATA=%lu call=%@ uuid=%@ name=%@",
              (unsigned long)[data length], call ? @"YES" : @"nil", SRUUID(call), SRNAME(call));
    } @catch (NSException *e) { SRLog(@"exc %@", e.reason); }
    return ((id (*)(id, SEL, id, NSError **))gOrigData)(self, _cmd, data, err);
}

static void SRHook(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) m = class_getClassMethod(c, sel);
    if (!m) { SRLog(@"missing %@", NSStringFromSelector(sel)); return; }
    *orig = method_setImplementation(m, imp);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.4 %@ ===", [[NSProcessInfo processInfo] processName]);
        Class p = objc_getClass("AVAudioPlayer");
        if (!p) { SRLog(@"AVAudioPlayer 不存在"); return; }
        SRHook(p, NSSelectorFromString(@"initWithContentsOfURL:error:"), (IMP)SRPlayerURL, &gOrigURL);
        SRHook(p, NSSelectorFromString(@"initWithData:error:"), (IMP)SRPlayerData, &gOrigData);
    }
}
