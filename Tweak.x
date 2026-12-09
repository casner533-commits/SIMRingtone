// SIMRingtone v0.13 — 只挂 AVAudioPlayer 的 URL 初始化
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

static IMP gURL;

static id SRPlayerURL(id self, SEL _cmd, id url, NSError **err) {
    @try {
        SRLog(@"HOOK playerURL %@", url);
    } @catch (NSException *e) {}
    return ((id (*)(id, SEL, id, NSError **))gURL)(self, _cmd, url, err);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.13 %@ ===", [[NSProcessInfo processInfo] processName]);
        Class c = objc_getClass("AVAudioPlayer");
        if (!c) { SRLog(@"无 AVAudioPlayer"); return; }
        Method m = class_getInstanceMethod(c, NSSelectorFromString(@"initWithContentsOfURL:error:"));
        if (!m) { SRLog(@"无 initWithContentsOfURL:error:"); return; }
        gURL = method_setImplementation(m, (IMP)SRPlayerURL);
        SRLog(@"installed, orig=%p", gURL);
    }
}
