// SIMRingtone v0.6 — 扫描铃声相关方法
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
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

static void SRDumpClass(NSString *name) {
    Class c = objc_getClass(name.UTF8String);
    if (!c) { SRLog(@"class %@ 不存在", name); return; }
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    NSMutableString *s = [NSMutableString string];
    for (unsigned int i = 0; i < n; i++) [s appendFormat:@"%@ ", NSStringFromSelector(method_getName(ms[i]))];
    free(ms);
    SRLog(@"=== %@ (%u) === %@", name, n, s);
}

static void SRScan(void) {
    int n = objc_getClassList(NULL, 0);
    Class *cs = (Class *)malloc(sizeof(Class) * n);
    if (!cs) return;
    n = objc_getClassList(cs, n);
    for (int i = 0; i < n; i++) {
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(cs[i], &mc);
        for (unsigned int j = 0; j < mc; j++) {
            NSString *sel = NSStringFromSelector(method_getName(ms[j]));
            if ([sel rangeOfString:@"Ringtone"].location != NSNotFound ||
                [sel rangeOfString:@"playAlert"].location != NSNotFound ||
                [sel rangeOfString:@"PlayTone"].location != NSNotFound ||
                [sel rangeOfString:@"playTone"].location != NSNotFound) {
                SRLog(@"  %@ :: %@", NSStringFromClass(cs[i]), sel);
            }
        }
        free(ms);
    }
    free(cs);
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.6 %@ ===", [[NSProcessInfo processInfo] processName]);
        SRDumpClass(@"TLToneManager");
        SRDumpClass(@"TLAlertQueuePlayerController");
        SRDumpClass(@"SBRingerControl");
        SRScan();
    }
}
