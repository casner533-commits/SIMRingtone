//  SIMRingtone — 双卡分卡铃声 · 探针版 (probe)
//  目标环境: iPhone 13 Pro Max / iOS 15.3.1 / Dopamine rootless (/var/jb)
//
//  这一版一个字都不 hook。它只做三件事:
//    1) 把注入进程里跟 SIM / 通话 / 铃声有关的类名、方法名写进日志
//    2) 用 CoreTelephony 的只读接口列出两路 SIM 的服务标识(slot id)
//    3) 挂 CTTelephonyCenter 的 CFNotification 观测(不是 hook),来电时
//       把 TUCall / TUCallCenter 的对象属性整份 dump 出来
//
//  目的: 拿到「两张卡打进来分别长什么样」的真实数据, 下一步才能写真正的
//        双卡铃声替换逻辑(见 README「日志怎么读」一节)。
//
//  日志: /tmp/SIMRingtone.log  (开不了就退回 /var/mobile/Library/Logs/SIMRingtone.log)
//  单文件超过 8MB 时自动清空重来, 不会无限膨胀。

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>
#import <pthread.h>
#import <stdio.h>
#import <time.h>
#import <sys/time.h>

static NSString *const kSIMRVersion  = @"0.1.4-probe";
static NSString *const kSIMRLogPath  = @"/tmp/SIMRingtone.log";
static NSString *const kSIMRFallback = @"/var/mobile/Library/Logs/SIMRingtone.log";
static NSString *const kSIMRLogDir   = @"/var/mobile/Library/Logs";

static int             gSIMRFd      = -1;
static pthread_mutex_t gSIMRLock    = PTHREAD_MUTEX_INITIALIZER;
static NSString       *gSIMRProc    = @"?";
static NSString       *gSIMRActual  = nil;   // 实际打开的日志路径
static const int       gSIMRObserver = 0x51524D;   // 仅作 CFNotification 的 observer token

#pragma mark - 日志

static void simr_open_locked(void)
{
    if (gSIMRFd >= 0) return;

    NSFileManager *fm = [NSFileManager defaultManager];

    // 首选 /tmp (mobile 一定有写权限, 不依赖 /var/mobile/Library/Logs 是否可写)
    NSString *path = kSIMRLogPath;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
    if (attrs) {
        unsigned long long size = [attrs[NSFileSize] unsignedLongLongValue];
        if (size > 8ULL * 1024ULL * 1024ULL) [fm removeItemAtPath:path error:NULL];
    }
    gSIMRFd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (gSIMRFd >= 0) {
        gSIMRActual = path;
        return;
    }

    // 退路: 系统日志目录
    [fm createDirectoryAtPath:kSIMRLogDir withIntermediateDirectories:YES attributes:nil error:NULL];
    path = kSIMRFallback;
    gSIMRFd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (gSIMRFd >= 0) gSIMRActual = path;
}

static void SIMRLog(NSString *fmt, ...)
{
    @autoreleasepool {
        va_list ap;
        va_start(ap, fmt);
        NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        if (!body) return;

        struct timeval tv;
        gettimeofday(&tv, NULL);
        struct tm tmval;
        localtime_r(&tv.tv_sec, &tmval);
        char stamp[16];
        strftime(stamp, sizeof(stamp), "%H:%M:%S", &tmval);

        NSString *line = [NSString stringWithFormat:@"%s.%03d [%@] %@\n",
                          stamp, (int)(tv.tv_usec / 1000), gSIMRProc, body];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (!data) return;

        pthread_mutex_lock(&gSIMRLock);
        simr_open_locked();
        if (gSIMRFd >= 0) {
            const char *bytes = (const char *)data.bytes;
            size_t remaining = data.length;
            while (remaining > 0) {
                ssize_t wrote = write(gSIMRFd, bytes, remaining);
                if (wrote <= 0) break;
                bytes += wrote;
                remaining -= (size_t)wrote;
            }
        }
        pthread_mutex_unlock(&gSIMRLock);
    }
}

#define SIMR_SECTION(expr)                                                    \
    do {                                                                      \
        @try { expr; }                                                         \
        @catch (NSException *e) {                                             \
            SIMRLog(@"[!] %s 抛异常: %@", #expr, e.reason);                   \
        }                                                                     \
    } while (0)

#pragma mark - 安全取值

static id SIMRSend(id obj, const char *name)
{
    if (!obj) return nil;
    SEL sel = sel_registerName(name);
    if (!sel || ![obj respondsToSelector:sel]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (NSException *e) {
        return nil;
    }
}

static NSString *SIMRDesc(id obj)
{
    if (!obj) return @"nil";
    @try {
        if ([obj isKindOfClass:[NSString class]]) return (NSString *)obj;
        if ([obj isKindOfClass:[NSUUID class]])   return [(NSUUID *)obj UUIDString];
        if ([obj isKindOfClass:[NSNumber class]]) return [(NSNumber *)obj stringValue];
        id d = SIMRSend(obj, "description");
        if ([d isKindOfClass:[NSString class]]) return (NSString *)d;
        return [NSString stringWithFormat:@"<%@>", NSStringFromClass([obj class])];
    } @catch (NSException *e) {
        return @"<err>";
    }
}

static NSString *SIMRTrim(NSString *s, NSUInteger limit)
{
    if (!s) return @"nil";
    if (s.length <= limit) return s;
    return [[s substringToIndex:limit] stringByAppendingString:@"…"];
}

static BOOL SIMRHasAny(NSString *s, NSArray<NSString *> *keys)
{
    if (!s) return NO;
    for (NSString *k in keys) {
        if ([s rangeOfString:k].location != NSNotFound) return YES;
    }
    return NO;
}

#pragma mark - 类名 / 方法名导出

static NSArray<NSString *> *SIMRAllClassNames(void)
{
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return @[];

    Class *classes = (Class *)calloc((size_t)count, sizeof(Class));
    if (!classes) return @[];

    count = objc_getClassList(classes, count);
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (int i = 0; i < count; i++) {
        const char *n = class_getName(classes[i]);
        if (n && n[0]) [out addObject:[NSString stringWithUTF8String:n]];
    }
    free(classes);
    return out;
}

static void SIMRDumpClassMap(void)
{
    NSArray<NSString *> *keys = @[ @"SIM", @"Telephony", @"Ringtone", @"Ringer",
                                   @"DualSim", @"Call", @"Subscription", @"CTXPC",
                                   @"TLAlert", @"CTServer" ];
    NSArray<NSString *> *all = SIMRAllClassNames();
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (NSString *name in all) {
        if (SIMRHasAny(name, keys)) [hits addObject:name];
    }
    [hits sortUsingSelector:@selector(compare:)];

    SIMRLog(@"-- 1. 类名清单: 命中 %lu / 本进程共 %lu --",
            (unsigned long)hits.count, (unsigned long)all.count);
    for (NSString *name in hits) SIMRLog(@"   %@", name);
    SIMRLog(@"-- 1. 结束 --");
}

static BOOL SIMRSafeGetterName(NSString *s)
{
    if (!s || s.length == 0) return NO;
    if ([s rangeOfString:@":"].location != NSNotFound) return NO;   // 只要 0 参 getter
    NSArray<NSString *> *blocked = @[ @"init", @"new", @"alloc", @"copy", @"mutableCopy",
                                      @"set", @"_", @"add", @"remove", @"insert", @"replace",
                                      @"apply", @"perform", @"invoke", @"send", @"cancel",
                                      @"answer", @"disconnect", @"hold", @"unhold",
                                      @"play", @"stop", @"start", @"begin", @"end",
                                      @"dealloc", @"retain", @"release", @"autorelease",
                                      @"finalize", @"swizzle" ];
    for (NSString *b in blocked) {
        if ([s hasPrefix:b]) return NO;
    }
    return YES;
}

static void SIMRLogValue(id obj, NSString *selName)
{
    if (!obj || !selName) return;
    SEL sel = sel_registerName(selName.UTF8String);
    if (!sel) return;

    @try {
        if (![obj respondsToSelector:sel]) return;
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2) return;

        const char *ret = sig.methodReturnType;
        if (!ret || !ret[0]) return;
        char t = ret[0];
        if (t == 'v' || t == '{' || t == '[' || t == '(' || t == '?' ||
            t == '^' || t == '*' || t == ':' || t == '#') return;

        if (t == 'B' || t == 'c') {
            BOOL v = ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
            SIMRLog(@"    %-32@ = %d", selName, (int)v);
        } else if (t == 'q' || t == 'Q' || t == 'i' || t == 'I' ||
                   t == 'l' || t == 'L' || t == 's' || t == 'S') {
            long long v = ((long long (*)(id, SEL))objc_msgSend)(obj, sel);
            SIMRLog(@"    %-32@ = %lld", selName, v);
        } else if (t == '@') {
            id v = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
            NSString *desc = SIMRTrim(SIMRDesc(v), 180);
            if (v && ![v isKindOfClass:[NSString class]] &&
                     ![v isKindOfClass:[NSNumber class]] &&
                     ![v isKindOfClass:[NSUUID class]]) {
                NSString *ident = SIMRDesc(SIMRSend(v, "identifier"));
                if (![ident isEqualToString:@"nil"]) {
                    desc = [NSString stringWithFormat:@"%@ <%@ id=%@>",
                            desc, NSStringFromClass([v class]), ident];
                }
            }
            SIMRLog(@"    %-32@ = %@", selName, desc);
        }
    } @catch (NSException *e) {
        SIMRLog(@"    %-32@ = <抛异常 %@>", selName, e.reason);
    }
}

// 只列举 0 参 getter 并逐个求值, 纯读, 不调用任何 setter/动作方法
static NSUInteger SIMRDumpObject(id obj, NSString *tag, NSUInteger cap)
{
    if (!obj) {
        SIMRLog(@"  {%@} = nil", tag);
        return 0;
    }
    SIMRLog(@"  {%@} %@ : %@", tag, NSStringFromClass([obj class]), SIMRTrim(SIMRDesc(obj), 160));

    NSMutableSet<NSString *>   *seen  = [NSMutableSet set];
    NSMutableArray<NSString *> *names = [NSMutableArray array];

    Class cls = [obj class];
    for (int depth = 0; depth < 5 && cls; depth++) {
        if (cls == [NSObject class] || cls == [NSProxy class]) break;
        unsigned int n = 0;
        Method *list = class_copyMethodList(cls, &n);
        if (list) {
            for (unsigned int i = 0; i < n; i++) {
                NSString *s = NSStringFromSelector(method_getName(list[i]));
                if (!s || [seen containsObject:s]) continue;
                [seen addObject:s];
                if (SIMRSafeGetterName(s)) [names addObject:s];
            }
            free(list);
        }
        cls = class_getSuperclass(cls);
    }

    [names sortUsingSelector:@selector(compare:)];
    NSUInteger shown = 0;
    for (NSString *s in names) {
        if (shown >= cap) {
            SIMRLog(@"    ...(还有 %lu 项未打印)", (unsigned long)(names.count - shown));
            break;
        }
        SIMRLogValue(obj, s);
        shown++;
    }
    return shown;
}

static void SIMRDumpMethodsForClass(NSString *name, NSUInteger cap, BOOL filtered)
{
    Class cls = objc_getClass(name.UTF8String);
    if (!cls) {
        SIMRLog(@"  [x] %@ 不存在于本进程", name);
        return;
    }
    NSArray<NSString *> *interesting = @[ @"ring", @"Ring", @"tone", @"Tone",
                                          @"sound", @"Sound", @"vibrat", @"Vibrat",
                                          @"alert", @"Alert", @"call", @"Call",
                                          @"sim", @"SIM", @"slot", @"Slot",
                                          @"play", @"Play", @"Slot", @"handle" ];
    NSMutableArray<NSString *> *sels = [NSMutableArray array];
    for (int pass = 0; pass < 2; pass++) {
        Class target = (pass == 0) ? cls : object_getClass((id)cls);   // pass1 = 类方法
        unsigned int n = 0;
        Method *list = class_copyMethodList(target, &n);
        if (!list) continue;
        for (unsigned int i = 0; i < n; i++) {
            NSString *s = NSStringFromSelector(method_getName(list[i]));
            if (!s) continue;
            if (filtered && !SIMRHasAny(s, interesting)) continue;
            [sels addObject:[NSString stringWithFormat:@"%@%@", (pass == 0 ? @"-" : @"+"), s]];
        }
        free(list);
    }
    [sels sortUsingSelector:@selector(compare:)];

    SIMRLog(@"  === %@  (%lu 个方法)%@ ===", name, (unsigned long)sels.count,
            filtered ? @" [已按关键字筛选]" : @"");
    NSUInteger shown = 0;
    for (NSString *s in sels) {
        if (shown >= cap) {
            SIMRLog(@"      ...(还有 %lu 项未打印)", (unsigned long)(sels.count - shown));
            break;
        }
        SIMRLog(@"      %@", s);
        shown++;
    }
}

static void SIMRDumpKeyClasses(void)
{
    SIMRLog(@"-- 2. 关键类方法表 --");
    NSArray<NSString *> *full = @[ @"TUCall", @"TUCallCenter", @"TUCallProvider",
                                   @"TUSenderIdentity", @"TLAlert", @"TLAlertConfiguration",
                                   @"TLAlertSystemSoundController", @"CSDCall",
                                   @"CTServiceDescriptor", @"CTXPCServiceSubscriptionContext" ];
    NSArray<NSString *> *filtered = @[ @"SBCallAlertDisplay", @"SBAudioController",
                                       @"SBSoundController", @"SBRingerControl",
                                       @"TUCallServicesInterface", @"CSDClient",
                                       @"CTTelephonyNetworkInfo", @"PHInCallRootViewController",
                                       @"SBVolumeControl", @"SBSoundWatchdog" ];
    for (NSString *name in full)     SIMRDumpMethodsForClass(name, 220, NO);
    for (NSString *name in filtered) SIMRDumpMethodsForClass(name, 120, YES);
    SIMRLog(@"-- 2. 结束 --");
}

#pragma mark - CoreTelephony 只读信息

static void *SIMRLoadCoreTelephony(void)
{
    static void *handle = NULL;
    static int tried = 0;
    if (!handle && !tried) {
        tried = 1;
        handle = dlopen("/System/Library/PrivateFrameworks/CoreTelephony.framework/CoreTelephony",
                        RTLD_LAZY);
    }
    return handle;
}

static void SIMRDumpSIMSlots(void)
{
    SIMRLog(@"-- 3. 两路 SIM 的服务标识 --");
    SIMRLoadCoreTelephony();

    Class ctnClass = objc_getClass("CTTelephonyNetworkInfo");
    if (!ctnClass) {
        SIMRLog(@"  [x] CTTelephonyNetworkInfo 不在本进程 (换个进程看, 见 README)");
        return;
    }
    id ni = [ctnClass new];
    if (!ni) {
        SIMRLog(@"  [x] CTTelephonyNetworkInfo 创建失败");
        return;
    }

    NSDictionary *providers = (NSDictionary *)SIMRSend(ni, "serviceSubscriberCellularProviders");
    if ([providers isKindOfClass:[NSDictionary class]] && providers.count > 0) {
        NSArray *keys = [[providers allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *slot in keys) {
            id carrier = providers[slot];
            SIMRLog(@"  slot %@ | carrier=%@ mcc=%@ mnc=%@ iso=%@",
                    slot,
                    SIMRTrim(SIMRDesc(SIMRSend(carrier, "carrierName")), 40),
                    SIMRDesc(SIMRSend(carrier, "mobileCountryCode")),
                    SIMRDesc(SIMRSend(carrier, "mobileNetworkCode")),
                    SIMRDesc(SIMRSend(carrier, "isoCountryCode")));
        }
    } else {
        SIMRLog(@"  serviceSubscriberCellularProviders 为空 (未插卡 / 本进程无权限)");
    }

    NSDictionary *rats = (NSDictionary *)SIMRSend(ni, "serviceCurrentRadioAccessTechnology");
    if ([rats isKindOfClass:[NSDictionary class]] && rats.count > 0) {
        NSArray *keys = [[rats allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *slot in keys) {
            SIMRLog(@"  slot %@ | RAT=%@", slot, SIMRDesc(rats[slot]));
        }
    }

    id subs = SIMRSend(ni, "serviceSubscriberCellularProvidersDidUpdateNotifier");
    (void)subs;   // 只确认存不存在, 不设置
    SIMRLog(@"-- 3. 结束 --");
}

static void SIMRDumpRingtonePrefs(void)
{
    SIMRLog(@"-- 4. 系统铃声相关偏好 (com.apple.springboard) --");
    CFStringRef domain = CFSTR("com.apple.springboard");
    CFArrayRef keyList = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keyList) {
        SIMRLog(@"  读不到偏好键列表");
        return;
    }
    NSArray *keys = (__bridge_transfer NSArray *)keyList;
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (id k in keys) {
        if (![k isKindOfClass:[NSString class]]) continue;
        if (SIMRHasAny((NSString *)k, @[ @"tone", @"Tone", @"ring", @"Ring",
                                        @"sound", @"Sound", @"vibrat", @"Vibrat" ])) {
            [hits addObject:(NSString *)k];
        }
    }
    [hits sortUsingSelector:@selector(compare:)];

    for (NSString *k in hits) {
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, domain);
        NSString *desc = v ? SIMRTrim(SIMRDesc((__bridge_transfer id)v), 200) : @"nil";
        SIMRLog(@"  %@ = %@", k, desc);
    }
    if (hits.count == 0) {
        SIMRLog(@"  (没有匹配键, 偏好键总数 %lu)", (unsigned long)keys.count);
    }
    SIMRLog(@"-- 4. 结束 --");
}

#pragma mark - CTTelephonyCenter 通知观测 (非 hook)

typedef CFNotificationCenterRef (*SIMR_CTCenterGetDefault)(void);
typedef void (*SIMR_CTCenterAddObserver)(CFNotificationCenterRef, const void *,
                                         CFNotificationCallback, CFStringRef,
                                         const void *, CFNotificationSuspensionBehavior);

static void SIMRDumpCallSnapshot(NSString *cause);

static void SIMRCTCallback(CFNotificationCenterRef center, void *observer,
                           CFNotificationName name, const void *object,
                           CFDictionaryRef userInfo)
{
    (void)center; (void)observer;
    @autoreleasepool {
        NSString *n = name ? (__bridge NSString *)name : @"?";
        id objectObj = (object != NULL) ? (__bridge id)(void *)object : nil;
        id infoObj   = (userInfo != NULL) ? (__bridge id)userInfo : nil;

        SIMRLog(@"[CT] %@", n);
        if (objectObj) SIMRLog(@"     object   = %@", SIMRTrim(SIMRDesc(objectObj), 200));
        if (infoObj)   SIMRLog(@"     userInfo = %@", SIMRTrim(SIMRDesc(infoObj), 400));

        if ([n.lowercaseString rangeOfString:@"call"].location != NSNotFound) {
            dispatch_async(dispatch_get_main_queue(), ^{
                @autoreleasepool { SIMRDumpCallSnapshot(n); }
            });
        }
    }
}

static void SIMRInstallCTObserver(void)
{
    SIMRLog(@"-- 5. CTTelephonyCenter 通知观测 --");
    void *h = SIMRLoadCoreTelephony();
    if (!h) {
        SIMRLog(@"  [x] CoreTelephony 打不开, 跳过");
        return;
    }
    SIMR_CTCenterGetDefault getDefault =
        (SIMR_CTCenterGetDefault)dlsym(h, "CTTelephonyCenterGetDefault");
    SIMR_CTCenterAddObserver addObserver =
        (SIMR_CTCenterAddObserver)dlsym(h, "CTTelephonyCenterAddObserver");
    if (!getDefault || !addObserver) {
        SIMRLog(@"  [x] CTTelephonyCenter 符号缺失, 跳过");
        return;
    }
    CFNotificationCenterRef center = getDefault();
    if (!center) {
        SIMRLog(@"  [x] CTTelephonyCenterGetDefault 返回空, 跳过");
        return;
    }
    addObserver(center, &gSIMRObserver, SIMRCTCallback, NULL, NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
    SIMRLog(@"  已挂上 (未 hook, 只旁观通知)");
    SIMRLog(@"-- 5. 结束 --");
}

#pragma mark - 来电快照

static void SIMRDumpCallSnapshot(NSString *cause)
{
    SIMRLog(@"---- 来电快照 (%@) ----", cause);

    Class centerClass = objc_getClass("TUCallCenter");
    if (!centerClass) {
        SIMRLog(@"  [x] TUCallCenter 不在本进程");
        return;
    }
    id center = SIMRSend((id)centerClass, "defaultCenter");
    if (!center) {
        SIMRLog(@"  [x] TUCallCenter.defaultCenter = nil");
        return;
    }

    NSArray *calls = (NSArray *)SIMRSend(center, "currentCalls");
    if ([calls isKindOfClass:[NSArray class]]) {
        SIMRLog(@"  currentCalls = %lu", (unsigned long)calls.count);
        NSUInteger idx = 0;
        for (id call in calls) {
            SIMRDumpObject(call, [NSString stringWithFormat:@"currentCalls[%lu]", (unsigned long)idx], 110);
            idx++;
        }
    } else {
        SIMRLog(@"  currentCalls = nil");
    }

    id front = SIMRSend(center, "frontmostCall");
    if (front) {
        SIMRDumpObject(front, @"frontmostCall", 160);
    } else {
        SIMRLog(@"  frontmostCall = nil");
    }

    // 顺手再列一次 SIM 槽位, 方便和这次来电对齐时间线
    SIMRDumpSIMSlots();
    SIMRLog(@"---- 来电快照 结束 ----");
}

#pragma mark - 入口

// 把日志前 3000 字塞进剪贴板, 用户直接粘贴就能发出来, 不用找文件
static void SIMRCopyToPasteboard(void)
{
    NSString *path = gSIMRActual ?: kSIMRLogPath;
    NSString *content = [NSString stringWithContentsOfFile:path
                                                  encoding:NSUTF8StringEncoding
                                                     error:NULL];
    if (content.length == 0) content = @"(log 文件是空的)";
    if (content.length > 3000) content = [content substringToIndex:3000];

    NSString *payload = [NSString stringWithFormat:@"[SIMRingtone %@ / %@]\n%@",
                         kSIMRVersion, gSIMRProc, content];

    Class pbClass = objc_getClass("UIPasteboard");
    if (!pbClass) return;
    id board = SIMRSend((id)pbClass, "generalPasteboard");
    if (!board) return;
    SEL setter = sel_registerName("setString:");
    if (![board respondsToSelector:setter]) return;

    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(board, setter, payload);
        SIMRLog(@"已把日志前 3000 字复制到剪贴板 (去微信/备忘录长按粘贴)");
    } @catch (NSException *e) {
        SIMRLog(@"复制到剪贴板失败: %@", e.reason);
    }
}

static void SIMRDumpEnvironment(void)
{
    NSProcessInfo *pi = [NSProcessInfo processInfo];
    NSFileManager *fm = [NSFileManager defaultManager];

    SIMRLog(@"==============================================================");
    SIMRLog(@"SIMRingtone %@  probe  (no hooks)", kSIMRVersion);
    SIMRLog(@"proc=%@ pid=%d uid=%d euid=%d", gSIMRProc, getpid(), getuid(), geteuid());
    SIMRLog(@"os=%@", SIMRTrim([pi operatingSystemVersionString], 120));
    SIMRLog(@"jailbreak: /var/jb exists=%d", (int)[fm fileExistsAtPath:@"/var/jb"]);

    void *ellekit = dlopen("/var/jb/usr/lib/libellekit.dylib", RTLD_LAZY | RTLD_NOLOAD);
    SIMRLog(@"injector: ellekit_loaded=%d substrate_sym=%d",
            (int)(ellekit != NULL),
            (int)(dlsym(RTLD_DEFAULT, "MSHookMessageEx") != NULL));

    const char *imgs[] = { "TelephonyUtilities", "CallKit", "CoreTelephony",
                           "ToneLibrary", "IncomingCallService" };
    for (size_t i = 0; i < sizeof(imgs) / sizeof(imgs[0]); i++) {
        SIMRLog(@"framework %-24s loaded=%d", imgs[i],
                (int)(objc_getClass(imgs[i]) != NULL ||
                      dlopen(([NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%s.framework/%s",
                              imgs[i], imgs[i]].UTF8String), RTLD_LAZY | RTLD_NOLOAD) != NULL));
    }

    SIMRLog(@"log path = %@", gSIMRActual ?: @"(打不开, 两条路都失败了)");
    SIMRLog(@"==============================================================");
}

// 纯 POSIX 写一行, 不碰任何 ObjC/CF: 用来判定"构造器到底有没有进得来"
static void simr_raw_boot(const char *tag)
{
    int fd = open("/tmp/SIMRingtone.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) return;
    char buf[160];
    int n = snprintf(buf, sizeof(buf), "---- %s ----\n", tag);
    if (n > 0) {
        ssize_t ignored = write(fd, buf, (size_t)n);
        (void)ignored;
    }
    close(fd);
}

__attribute__((constructor))
static void SIMRingtoneInit(void)
{
    simr_raw_boot("ctor entered, raw write ok");

    @try {
        @autoreleasepool {
            NSString *proc = [[NSProcessInfo processInfo] processName];
            gSIMRProc = proc.length ? proc : @"?";

            SIMRDumpEnvironment();

            // 重活儿推迟 1.5s 到主队列做, 不拖慢 SpringBoard 启动;
            // 这时 runloop 已经在跑, CFPreferences / CT 调用都稳。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    SIMR_SECTION(SIMRDumpClassMap());
                    SIMR_SECTION(SIMRDumpKeyClasses());
                    SIMR_SECTION(SIMRDumpSIMSlots());
                    SIMR_SECTION(SIMRDumpRingtonePrefs());
                    SIMR_SECTION(SIMRInstallCTObserver());
                    SIMRLog(@"=== PROBE READY: 现在用两张卡各打一通进来 ===");
                    SIMR_SECTION(SIMRCopyToPasteboard());
                }
            });
        }
    } @catch (NSException *e) {
        simr_raw_boot("ctor objc layer threw");
    }
}
