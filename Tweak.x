// SIMRingtone v0.12 — 只挂 TUCallProvider.setRingtoneSoundURL:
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

static IMP gSet;

static void SRSet(id self, SEL _cmd, id url) {
    @try {
        SRLog(@"HOOK provider setRingtoneSoundURL: %@", url);
    } @catch (NSException *e) {}
    ((void (*)(id, SEL, id))gSet)(self, _cmd, url);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.12 %@ ===", [[NSProcessInfo processInfo] processName]);
        Class c = objc_getClass("TUCallProvider");
        if (!c) { SRLog(@"无 TUCallProvider"); return; }
        Method m = class_getInstanceMethod(c, NSSelectorFromString(@"setRingtoneSoundURL:"));
        if (!m) { SRLog(@"无 setRingtoneSoundURL:"); return; }
        gSet = method_setImplementation(m, (IMP)SRSet);
        SRLog(@"installed, orig=%p", gSet);
    }
}
