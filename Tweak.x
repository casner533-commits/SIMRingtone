// SIMRingtone v0.9 — 探 AVSystemController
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

typedef void (*MSHookFunction_t)(void *, void *, void **);

static void SRDump(NSString *cls) {
    Class c = objc_getClass(cls.UTF8String);
    if (!c) { SRLog(@"class %@ 不存在", cls); return; }
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    NSMutableString *s = [NSMutableString string];
    for (unsigned int i = 0; i < n; i++) [s appendFormat:@"%@ ", NSStringFromSelector(method_getName(ms[i]))];
    free(ms);
    SRLog(@"=== %@ (%u) === %@", cls, n, s);
}

static IMP gSet, gGet;

static BOOL SRSet(id self, SEL _cmd, id val, id key, id *err) {
    NSString *v = [val isKindOfClass:[NSString class]] ? val : [val description];
    if (v.length > 120) v = [v substringToIndex:120];
    SRLog(@"AVSC set %@ = %@", key, v);
    return ((BOOL (*)(id, SEL, id, id, id *))gSet)(self, _cmd, val, key, err);
}

static id SRGet(id self, SEL _cmd, id val, id key, id *err) {
    id r = ((id (*)(id, SEL, id, id, id *))gGet)(self, _cmd, val, key, err);
    SRLog(@"AVSC get %@ = %@", key, r);
    return r;
}

__attribute__((constructor)) static void SRInit(void) {
    @autoreleasepool {
        SRLog(@"=== v0.9 %@ ===", [[NSProcessInfo processInfo] processName]);
        SRDump(@"AVSystemController");
        void *h = dlopen("/var/jb/usr/lib/libsubstrate.dylib", RTLD_NOW);
        if (!h) { SRLog(@"substrate 加载失败"); return; }
        MSHookFunction_t hookfunc = (MSHookFunction_t)dlsym(h, "MSHookFunction");
        Class c = objc_getClass("AVSystemController");
        if (!c || !hookfunc) { SRLog(@"无类或无 hook"); return; }
        Method m = class_getInstanceMethod(c, NSSelectorFromString(@"setAttribute:forKey:error:"));
        if (m) hookfunc((void *)method_getImplementation(m), (void *)SRSet, (void **)&gSet);
        else SRLog(@"missing setAttribute");
        Method g = class_getInstanceMethod(c, NSSelectorFromString(@"getAttribute:forKey:error:"));
        if (g) hookfunc((void *)method_getImplementation(g), (void *)SRGet, (void **)&gGet);
        else SRLog(@"missing getAttribute");
    }
}
