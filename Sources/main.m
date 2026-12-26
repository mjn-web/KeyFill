// SPDX-License-Identifier: GPL-3.0-only
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
#import <Security/Security.h>
#import <dlfcn.h>
#import <libproc.h>
#import <signal.h>
static NSStatusItem *bar;
static NSImage *menuIcon;
static NSMenuItem *state;
static BOOL mapped, paused, busy, configured;
static EventHotKeyRef hot;
static pid_t dest;
static double last, trial;
static volatile sig_atomic_t stop;
static void finish(int sig) { stop = 1; }
static NSString *const service = @"local.keyfill.KeyFill";
static NSDictionary *query(void) {
    return @{
        (__bridge id)kSecClass : (id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService : service,
        (__bridge id)kSecAttrAccount : NSUserName()
    };
}
static void message(NSString *s) {
    NSAlert *a = [NSAlert new];
    a.messageText = s;
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
}
// 只接受当前已解锁会话中唯一的系统认证进程
static id attr(AXUIElementRef e, CFStringRef k) {
    CFTypeRef v = NULL;
    if (e)
        AXUIElementCopyAttributeValue(e, k, &v);
    return CFBridgingRelease(v);
}
// 诊断只记录固定文案，保存在当前进程内，不写文件、不读取表单内容。
static NSMutableArray<NSString *> *history;
static NSString *reason, *previous;
static NSDateFormatter *fmt;
static void note(NSString *text) {
    if (!text.length || [previous isEqual:text])
        return;
    if (!history) {
        history = [NSMutableArray array];
        fmt = [NSDateFormatter new];
        fmt.dateFormat = @"HH:mm:ss";
    }
    previous = text;
    [history insertObject:[NSString stringWithFormat:@"%@  %@", [fmt stringFromDate:[NSDate date]], text]
                  atIndex:0];
    if (history.count > 40)
        [history removeLastObject];
}
static pid_t fail(NSString *text) {
    reason = text;
    return 0;
}
static pid_t settingsTarget(void) {
    NSRunningApplication *a = NSWorkspace.sharedWorkspace.frontmostApplication;
    BOOL vault =
        [a.executableURL.path isEqual:@"/System/Applications/Passwords.app/Contents/MacOS/Passwords"];
    BOOL store =
        [a.executableURL.path isEqual:@"/System/Applications/App Store.app/Contents/MacOS/App Store"];
    if (!store && !vault &&
        ![a.executableURL.path
            isEqual:@"/System/Applications/System Settings.app/Contents/MacOS/System Settings"])
        return fail(@"未检测到支持的系统认证窗口");
    NSString *host = store ? @"App Store 密码库" : vault ? @"苹果密码" : @"系统设置";
    AXUIElementRef app = AXUIElementCreateApplication(a.processIdentifier);
    AXUIElementSetMessagingTimeout(app, 0.12);
    id f = attr(app, kAXFocusedUIElementAttribute);
    CFRelease(app);
    AXUIElementRef el = (__bridge AXUIElementRef)f;
    if (![attr(el, kAXSubroleAttribute) isEqual:@"AXSecureTextField"])
        return fail([host stringByAppendingString:@" · 未聚焦安全输入框"]);
    pid_t p = 0;
    AXUIElementGetPid(el, &p);
    pid_t matched = 0;
    for (NSRunningApplication *r in NSWorkspace.sharedWorkspace.runningApplications) {
        if (![r.executableURL.path
                isEqual:@"/System/Library/PrivateFrameworks/LocalAuthenticationUI.framework/Versions/A/"
                        @"XPCServices/LocalAuthenticationRemoteService.xpc/Contents/MacOS/"
                        @"LocalAuthenticationRemoteService"])
            continue;
        AXUIElementRef remote = AXUIElementCreateApplication(r.processIdentifier);
        AXUIElementSetMessagingTimeout(remote, 0.15);
        id field = attr(remote, kAXFocusedUIElementAttribute);
        CFRelease(remote);
        if (field && CFEqual((__bridge CFTypeRef)field, el)) {
            matched = r.processIdentifier;
            break;
        }
    }
    if (!matched)
        return fail([host stringByAppendingString:@" · 与系统认证服务的焦点不一致"]);
    id group = attr(el, kAXParentAttribute);
    id sheet = attr((__bridge AXUIElementRef)group, kAXParentAttribute);
    if (store) {
        // 仅允许自动填充的本机解锁表单。外层 Apple 账户与付款表单不接收按键。
        id panel = attr((__bridge AXUIElementRef)sheet, kAXParentAttribute);
        pid_t owner = 0;
        if (panel)
            AXUIElementGetPid((__bridge AXUIElementRef)panel, &owner);
        char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        if (p <= 0 || proc_pidpath(p, path, sizeof(path)) <= 0 ||
            strcmp(path + (!strncmp(path, "/System/Volumes/Preboot/Cryptexes/OS/",
                                    strlen("/System/Volumes/Preboot/Cryptexes/OS/"))
                               ? strlen("/System/Volumes/Preboot/Cryptexes/OS")
                               : 0),
                   "/System/Library/PrivateFrameworks/SafariPlatformSupport.framework/Versions/A/"
                   "XPCServices/com.apple.SafariPlatformSupport.Helper.xpc/Contents/MacOS/"
                   "com.apple.SafariPlatformSupport.Helper") ||
            owner != a.processIdentifier ||
            ![attr((__bridge AXUIElementRef)panel, kAXRoleAttribute) isEqual:@"AXSheet"] ||
            ![attr((__bridge AXUIElementRef)group, kAXSubroleAttribute) isEqual:@"AXHostingView"] ||
            ![attr((__bridge AXUIElementRef)sheet, kAXSubroleAttribute) isEqual:@"AXHostingView"])
            return fail(@"App Store · 非密码库解锁表单");
    } else if (vault) {
        id window = attr((__bridge AXUIElementRef)sheet, kAXParentAttribute);
        if (p != a.processIdentifier ||
            ![attr((__bridge AXUIElementRef)sheet, kAXSubroleAttribute) isEqual:@"AXHostingView"] ||
            ![attr((__bridge AXUIElementRef)window, kAXSubroleAttribute) isEqual:@"AXStandardWindow"])
            return fail(@"苹果密码 · 非已验证的解锁窗口");
    } else if (![attr((__bridge AXUIElementRef)sheet, kAXRoleAttribute) isEqual:@"AXSheet"])
        return fail(@"系统设置 · 不是内嵌认证表单");
    reason = [host stringByAppendingString:@" · 系统本地认证服务"];
    return matched;
}
static pid_t target(void) {
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    if (![session[@"kCGSSessionOnConsoleKey"] boolValue] ||
        [session[@"CGSSessionScreenIsLocked"] boolValue] ||
        ![session[@"kCGSessionLoginDoneKey"] boolValue])
        return fail(@"会话锁定或未登录");
    reason = @"未检测到支持的系统认证窗口";
    NSArray *wins =
        CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    pid_t pid = 0;
    for (NSDictionary *w in wins) {
        if (![w[@"kCGWindowOwnerName"] isEqual:@"SecurityAgent"] ||
            [w[@"kCGWindowAlpha"] doubleValue] <= 0 || [w[@"kCGWindowBounds"][@"Width"] intValue] < 180 ||
            [w[@"kCGWindowBounds"][@"Height"] intValue] < 80)
            continue;
        int p = [w[@"kCGWindowOwnerPID"] intValue];
        NSString *path =
            [NSRunningApplication runningApplicationWithProcessIdentifier:p].executableURL.path;
        if (![path isEqual:@"/System/Library/Frameworks/Security.framework/Versions/A/MachServices/"
                           @"SecurityAgent.bundle/Contents/MacOS/SecurityAgent"])
            continue;
        if (pid && pid != p)
            return fail(@"存在多个系统认证进程，停止填入");
        pid = p;
    }
    if (!pid)
        return settingsTarget();
    AXUIElementRef agent = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(agent, 0.15);
    id field = attr(agent, kAXFocusedUIElementAttribute);
    CFRelease(agent);
    id role = attr((__bridge AXUIElementRef)field, kAXSubroleAttribute);
    if (![role isEqual:@"AXSecureTextField"])
        return fail(@"SecurityAgent · 未确认密码框焦点");
    reason = @"SecurityAgent · 独立系统认证窗口";
    return pid;
}
static NSString *hid(NSString *op, NSString *arg) {
    NSTask *t = [NSTask new];
    t.launchPath = @"/usr/bin/hidutil";
    t.arguments = @[
        @"property", @"--matching",
        @"{\"VendorID\":76,\"ProductID\":800,\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}", op, arg
    ];
    NSPipe *pipe = [NSPipe pipe];
    t.standardOutput = pipe;
    if (![t launchAndReturnError:nil])
        return nil;
    NSData *d = [pipe.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    return t.terminationStatus ? nil : [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}
static BOOL ours(NSString *x) {
    return [x containsString:@"51539607966"] && [x containsString:@"30064771181"] &&
           [x componentsSeparatedByString:@"MappingSrc"].count == 2;
}
// 退出认证场景时，仅撤销本程序使用的单条映射。
static void clearMap(void) {
    NSString *x = hid(@"--get", @"UserKeyMapping");
    if (ours(x))
        hid(@"--set", @"{\"UserKeyMapping\":[]}");
    mapped = NO;
    dest = 0;
}
static BOOL valid(NSData *d) {
    if (d.length != 6)
        return NO;
    const unsigned char *p = d.bytes;
    for (int i = 0; i < 6; i++)
        if (p[i] < '0' || p[i] > '9')
            return NO;
    return YES;
}
static double down;
static pid_t pressed;
#ifdef KEYFILL_TEST
static int locks, fills;
#endif
static void lockNow(void) {
    note(@"长按 · 已请求锁屏");
    down = 0;
    pressed = 0;
#ifdef KEYFILL_TEST
    locks++;
    return;
#endif
    int (*lock)(void) = dlsym(
        dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
        "SACLockScreenImmediate");
    if (lock)
        lock();
    else
        NSBeep();
}
// 按下时启动长按判定，松开时才处理短按。
static OSStatus hit(EventHandlerCallRef a, EventRef b, void *c) {
    double stamp = GetEventTime(b);
    if (GetEventKind(b) == kEventHotKeyPressed) {
        if (!down && mapped && !busy && !paused) {
            down = stamp;
            pressed = dest;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC),
                           dispatch_get_main_queue(), ^{
                             if (down == stamp)
                                 lockNow();
                           });
        }
        return 0;
    }
    if (!down)
        return 0;
    if (stamp - down >= 0.6) {
        lockNow();
        return 0;
    }
    down = 0;
    if (pressed != dest) {
        note(@"按键期间目标变化，已取消");
        return 0;
    }
#ifdef KEYFILL_TEST
    fills++;
    return 0;
#endif
    double now = NSProcessInfo.processInfo.systemUptime;
    pid_t p = dest;
    if (!p || !mapped || busy || paused || now - last < 1.5 || target() != p ||
        CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) &
            (kCGEventFlagMaskControl | kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate |
             kCGEventFlagMaskShift)) {
        note(@"未发送 · 目标变化、组合键或重复触发");
        return 0;
    }
    last = now;
    busy = YES;
    NSMutableDictionary *q = query().mutableCopy;
    q[(id)kSecReturnData] = @YES;
    q[(id)kSecUseAuthenticationUI] = (id)kSecUseAuthenticationUIFail;
    BOOL test = trial > now;
    CFTypeRef result = NULL;
    OSStatus err = test ? 0 : SecItemCopyMatching((__bridge CFDictionaryRef)q, &result);
    NSData *d = test ? [@"777777" dataUsingEncoding:NSUTF8StringEncoding] : CFBridgingRelease(result);
    if (!err && valid(d)) {
        const unsigned char *s = d.bytes;
        const int keys[] = {29, 18, 19, 20, 21, 23, 22, 26, 28, 25};
        for (int i = 0; i < 6; i++) {
            if (target() != p) {
                note(@"输入途中认证目标改变，已中止");
                break;
            }
            for (int j = 1; j >= 0; j--) {
                CGEventRef ev = CGEventCreateKeyboardEvent(NULL, keys[s[i] - '0'], j);
                CGEventSetFlags(ev, 0);
                CGEventPostToPid(p, ev);
                CFRelease(ev);
            }
            if (i == 5)
                note(test ? @"已发送测试按键，未提交" : @"已发送填入按键，未提交");
            usleep(35000);
        }
    } else {
        paused = YES;
        state.title = @"钥匙串不可用，请重新设置";
        note(state.title);
    }
    trial = 0;
    busy = NO;
    return 0;
}
@interface Agent : NSObject <NSApplicationDelegate>
@end
@implementation Agent
- (void)tick {
    if (stop) {
        [NSApp terminate:nil];
        return;
    }
    if (busy)
        return;
    BOOL allowed = AXIsProcessTrusted() && CGPreflightPostEventAccess();
    BOOL testing = trial > NSProcessInfo.processInfo.systemUptime;
    pid_t p = (!paused && (configured || testing) && allowed && hot) ? target() : 0;
    if (mapped && dest != p && !down)
        clearMap();
    if (p && !mapped) {
        NSString *x = hid(@"--get", @"UserKeyMapping");
        if ([x containsString:@"UserKeyMapping"] && ![x containsString:@"MappingSrc"]) {
            hid(@"--set", @"{\"UserKeyMapping\":[{\"HIDKeyboardModifierMappingSrc\":0xC0000019E,"
                          @"\"HIDKeyboardModifierMappingDst\":0x70000006D}]}");
            mapped = ours(hid(@"--get", @"UserKeyMapping"));
            if (mapped)
                dest = p;
        }
    }
    NSString *label = mapped ? (testing ? @"试填" : @"填入") : @"";
    NSImage *icon = mapped ? nil : menuIcon;
    if (bar.button.image != icon || ![bar.button.title isEqual:label]) {
        bar.button.image = icon;
        bar.button.imagePosition = mapped ? NSNoImage : NSImageOnly;
        bar.button.title = label;
        bar.button.accessibilityLabel = mapped ? label : @"KeyFill";
    }
    if (!paused)
        state.title = !hot                      ? @"F18 被占用"
                      : !allowed                ? @"请开启辅助功能"
                      : !configured && !testing ? @"请设置六位密码"
                      : mapped                  ? @"短按填入，长按锁屏"
                      : p                       ? @"键盘映射不可用"
                                                : (testing ? @"等待测试弹窗" : @"已就绪，等待系统授权");
    if (paused || !allowed || !hot || (!configured && !testing))
        note(state.title);
    else if (p)
        note([reason stringByAppendingString:mapped ? (testing ? @" · 试填" : @" · 填入")
                                                    : @" · 键盘未连接或映射冲突"]);
    else
        note(reason);
}
- (void)diagnose:(id)sender {
    NSAlert *a = [NSAlert new];
    a.messageText = @"KeyFill 认证诊断";
    a.informativeText =
        @"最近 40 条状态变化，最新在上。仅保存在内存，退出即清空。发送按键不代表授权成功。";
    NSScrollView *v = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 460, 260)];
    v.hasVerticalScroller = YES;
    NSTextView *text = [[NSTextView alloc] initWithFrame:v.contentView.bounds];
    text.editable = NO;
    text.selectable = YES;
    text.font = [NSFont systemFontOfSize:13];
    text.string = [history componentsJoinedByString:@"\n"] ?: @"";
    v.documentView = text;
    a.accessoryView = v;
    [a addButtonWithTitle:@"关闭"];
    [a addButtonWithTitle:@"清空记录"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] == NSAlertSecondButtonReturn) {
        [history removeAllObjects];
        previous = nil;
    }
}
- (void)trialMode:(id)s {
    {
        paused = NO;
        trial = NSProcessInfo.processInfo.systemUptime + 120;
        [self tick];
    }
}
- (void)setup:(id)sender {
    trial = 0;
    if (busy)
        return;
    busy = YES;
    clearMap();
    NSAlert *a = [NSAlert new];
    a.messageText = @"设置本机六位登录密码";
    a.informativeText =
        @"仅保存到本机登录钥匙串。请重复输入确认。\n出现系统授权框时，先点空白密码栏，看到菜单栏「填入」"
        @"再按锁屏键。不会自动提交。任何能使用已解锁电脑的人都能触发填入。";
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 70)];
    NSSecureTextField *f = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 40, 300, 26)],
                      *g = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 4, 300, 26)];
    f.placeholderString = @"六位数字";
    g.placeholderString = @"再次输入";
    [v addSubview:f];
    [v addSubview:g];
    a.accessoryView = v;
    [a addButtonWithTitle:@"保存到钥匙串"];
    [a addButtonWithTitle:@"取消"];
    a.window.initialFirstResponder = f;
    f.nextKeyView = g;
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] == NSAlertFirstButtonReturn) {
        NSData *d = [f.stringValue dataUsingEncoding:NSUTF8StringEncoding];
        BOOL ok = valid(d) && [g.stringValue isEqual:f.stringValue];
        f.stringValue = @"";
        g.stringValue = @"";
        if (!ok)
            message(@"请输入两次相同的六位数字，未保存。");
        else {
            NSDictionary *val = @{(id)kSecValueData : d};
            NSMutableDictionary *add = query().mutableCopy;
            [add addEntriesFromDictionary:val];
            OSStatus e = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
            if (e == errSecDuplicateItem)
                e = SecItemUpdate((__bridge CFDictionaryRef)query(), (__bridge CFDictionaryRef)val);
            if (!e) {
                configured = YES;
                paused = NO;
                [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"paused"];
            } else
                message([NSString stringWithFormat:@"钥匙串保存失败（%d）", (int)e]);
        }
    }
    busy = NO;
    [self tick];
}
- (void)toggle:(id)s {
    paused = !paused;
    [NSUserDefaults.standardUserDefaults setBool:paused forKey:@"paused"];
    if (paused)
        state.title = @"已暂停";
    [self tick];
}
- (void)remove:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"删除 KeyFill 保存的密码？";
    [a addButtonWithTitle:@"取消"];
    [a addButtonWithTitle:@"删除"];
    if ([a runModal] != NSAlertSecondButtonReturn)
        return;
    OSStatus e = SecItemDelete((__bridge CFDictionaryRef)query());
    if (!e || e == errSecItemNotFound) {
        configured = NO;
        clearMap();
        state.title = @"未设置密码";
    } else
        message(@"未能删除钥匙串项目");
}
- (void)applicationWillTerminate:(NSNotification *)n {
    clearMap();
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    clearMap();
    signal(SIGTERM, finish);
    configured = SecItemCopyMatching((__bridge CFDictionaryRef)query(), NULL) == 0;
    paused = [NSUserDefaults.standardUserDefaults boolForKey:@"paused"];
    menuIcon = [[NSImage alloc] initWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"KeyFill"
                                                                                     ofType:@"icns"]];
    menuIcon.size = NSMakeSize(21, 21);
    menuIcon.template = NO;
    bar = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSMenu *m = [NSMenu new];
    bar.menu = m;
    state = [m addItemWithTitle:@"已暂停" action:nil keyEquivalent:@""];
    [m addItemWithTitle:@"认证诊断…" action:@selector(diagnose:) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"下一次使用测试数字（两分钟内有效）"
                 action:@selector(trialMode:)
          keyEquivalent:@""]
        .target = self;
    [m addItemWithTitle:@"设置或修改密码…" action:@selector(setup:) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"暂停或恢复" action:@selector(toggle:) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"删除已存密码…" action:@selector(remove:) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"退出" action:@selector(terminate:) keyEquivalent:@""];
    EventTypeSpec t[] = {{kEventClassKeyboard, kEventHotKeyPressed},
                         {kEventClassKeyboard, kEventHotKeyReleased}};
    InstallApplicationEventHandler(hit, 2, t, NULL, NULL);
    RegisterEventHotKey(kVK_F18, 0, (EventHotKeyID){123, 1}, GetApplicationEventTarget(), 0, &hot);
    [self tick];
    [NSTimer scheduledTimerWithTimeInterval:0.35
                                    repeats:YES
                                      block:^(NSTimer *t) {
                                        [self tick];
                                      }];
    if (!configured && ![NSUserDefaults.standardUserDefaults boolForKey:@"asked"]) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"asked"];
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)
                                          @{(__bridge id)kAXTrustedCheckOptionPrompt : @YES});
    }
}
@end
#ifndef KEYFILL_TEST
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Agent *a = [Agent new];
        NSApp.delegate = a;
        [NSApp run];
        return 0;
    }
}
#endif
