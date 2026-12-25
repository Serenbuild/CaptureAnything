/* 常驻进程：菜单栏图标和全局快捷键，别的什么都不做。
   截图、识别、录屏都在按需启动的 CaptureWorker 里完成，做完即退出。
   这里只用到 AppKit 的状态栏部分，内存下限由 AppKit 决定（约 12 MB）。 */
#import <AppKit/AppKit.h>
#include <Carbon/Carbon.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <malloc/malloc.h>
#include <signal.h>
#include <spawn.h>
#include <sys/file.h>
#include "Shared.h"

extern char **environ;

static char worker_path[4096];
static int worker_pipe = -1;
static pid_t worker_pid = 0;
static unsigned conflicts = 0;
static EventHotKeyRef registered[8];

/* 顺序要和 App/Hotkeys.swift 的 actions 一致，冲突标记按位置对应。 */
static const struct { const char *command; UInt32 key; const char *letter; const char *title; const char *english; } keys[] = {
    { "capture", CA_CAPTURE_CODE, CA_CAPTURE_LETTER, "截图", "Capture" },
    { "library", CA_LIBRARY_CODE, CA_LIBRARY_LETTER, "截图库…", "Library…" },
};
#define KEY_COUNT (sizeof keys / sizeof keys[0])

/* 界面语言和 App/Language.swift 读同一个键，没选过时跟随系统。 */
static BOOL chinese(void) {
    id chosen = [NSUserDefaults.standardUserDefaults objectForKey:@CA_KEY_CHINESE];
    if (chosen) return [chosen boolValue];
    return [NSLocale.preferredLanguages.firstObject hasPrefix:@"zh"];
}
static NSString *L(NSString *zh, NSString *en) { return chinese() ? zh : en; }

static int spawn_worker(void) {
    int fds[2];
    if (pipe(fds) != 0) return 0;
    fcntl(fds[1], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, fds[0], STDIN_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    char *argv[] = { worker_path, "--agent", NULL };
    pid_t pid;
    int status = posix_spawn(&pid, worker_path, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[0]);
    if (status != 0) {
        close(fds[1]);
        fprintf(stderr, "无法启动 CaptureWorker: %s\n", strerror(status));
        return 0;
    }
    worker_pid = pid;
    worker_pipe = fds[1];
    return 1;
}

static void send_command(const char *command) {
    char line[32];
    int length = snprintf(line, sizeof line, "%s\n", command);
    for (int attempt = 0; attempt < 2; attempt++) {
        /* kill(pid, 0) 失败说明上一个 worker 已经空闲退出。 */
        if (worker_pipe >= 0 && kill(worker_pid, 0) == 0 &&
            write(worker_pipe, line, (size_t)length) == length) return;
        if (worker_pipe >= 0) close(worker_pipe);
        worker_pipe = -1;
        if (!spawn_worker()) return;
    }
}

static OSStatus on_hotkey(EventHandlerCallRef next, EventRef event, void *context) {
    (void)next; (void)context;
    EventHotKeyID key;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL,
                          sizeof key, NULL, &key) != noErr || key.id >= KEY_COUNT)
        return eventNotHandledErr;
    send_command(keys[key.id].command);
    return noErr;
}

/* 用户在设置里改过的快捷键优先，否则用默认值。code 为 -1 表示停用。 */
static void current_key(NSUInteger i, NSInteger *code, NSInteger *mods, NSString **letter) {
    *code = keys[i].key;
    *mods = cmdKey | optionKey;
    *letter = @(keys[i].letter);
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:[@CA_KEY_HOTKEY_PREFIX stringByAppendingString:@(keys[i].command)]];
    NSNumber *c = saved[@"code"], *m = saved[@"mods"];
    NSString *k = saved[@"key"];
    if ([c isKindOfClass:NSNumber.class] && [m isKindOfClass:NSNumber.class] && [k isKindOfClass:NSString.class]) {
        *code = c.integerValue;
        *mods = m.integerValue;
        *letter = k;
    }
}

static void unregister_hotkeys(void) {
    for (NSUInteger i = 0; i < KEY_COUNT; i++) {
        if (registered[i]) UnregisterEventHotKey(registered[i]);
        registered[i] = NULL;
    }
}

/* 普通方式注册同一个组合，两个应用都会成功，所以占用要主动查：
   一是系统设置里开着的快捷键，二是被别的应用独占的组合。
   别的应用用普通方式注册的，系统没有办法查到。 */
static BOOL hotkey_taken(NSInteger code, NSInteger mods, EventHotKeyID identifier) {
    CFArrayRef system = NULL;
    BOOL taken = NO;
    if (CopySymbolicHotKeys(&system) == noErr && system) {
        for (NSDictionary *entry in (__bridge NSArray *)system) {
            if ([entry[(__bridge NSString *)kHISymbolicHotKeyEnabled] boolValue] &&
                [entry[(__bridge NSString *)kHISymbolicHotKeyCode] integerValue] == code &&
                [entry[(__bridge NSString *)kHISymbolicHotKeyModifiers] integerValue] == mods) taken = YES;
        }
    }
    if (system) CFRelease(system);
    if (taken) return YES;
    EventHotKeyRef probe = NULL;
    OSStatus status = RegisterEventHotKey((UInt32)code, (UInt32)mods, identifier, GetApplicationEventTarget(),
                                          kEventHotKeyExclusive, &probe);
    if (probe) UnregisterEventHotKey(probe);
    return status == eventHotKeyExistsErr;
}

/* 量内存时（--measure-idle）不改用户的设置。 */
static void register_hotkeys(BOOL record) {
    unregister_hotkeys();
    conflicts = 0;
    for (NSUInteger i = 0; i < KEY_COUNT; i++) {
        NSInteger code, mods;
        NSString *letter;
        current_key(i, &code, &mods, &letter);
        if (code < 0) continue;
        EventHotKeyID identifier = { 'CAPA', (UInt32)i };
        if (hotkey_taken(code, mods, identifier)) conflicts |= 1u << i;
        if (RegisterEventHotKey((UInt32)code, (UInt32)mods, identifier, GetApplicationEventTarget(), 0,
                                &registered[i]) != noErr)
            conflicts |= 1u << i;
    }
    if (record) [NSUserDefaults.standardUserDefaults setInteger:conflicts forKey:@CA_KEY_HOTKEY_FAILURES];
}

/* 取景框，左上角框外一个小圆点，和应用图标一致。自己画比载入系统符号省内存。 */
static NSImage *status_icon(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [NSColor.blackColor set];
        NSBezierPath *corners = [NSBezierPath bezierPath];
        corners.lineWidth = 1.3;
        corners.lineCapStyle = NSLineCapStyleRound;
        corners.lineJoinStyle = NSLineJoinStyleRound;
        const CGFloat xs[] = { 4.4, 16.4 }, ys[] = { 1.6, 13.6 }, arm = 3.5;
        for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) {
            NSPoint corner = NSMakePoint(xs[i], ys[j]);
            NSPoint end = NSMakePoint(xs[i] + (i ? -arm : arm), ys[j]);
            [corners moveToPoint:NSMakePoint(xs[i], ys[j] + (j ? -arm : arm))];
            [corners appendBezierPathWithArcFromPoint:corner toPoint:end radius:2];
            [corners lineToPoint:end];
        }
        [corners stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1.0, 14.3, 2.7, 2.7)] fill];
        return YES;
    }];
    image.template = YES;
    image.accessibilityDescription = @"CaptureAnything";
    return image;
}

static void report_idle(void) {
    task_vm_info_data_t vm;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) != KERN_SUCCESS) exit(2);
    printf("agent phys_footprint=%llu KiB rss=%llu KiB conflicts=%u\n",
           (unsigned long long)vm.phys_footprint / 1024,
           (unsigned long long)vm.resident_size / 1024, conflicts);
    for (NSUInteger i = 0; i < KEY_COUNT; i++) {
        NSInteger code, mods;
        NSString *letter;
        current_key(i, &code, &mods, &letter);
        printf("hotkey %s code=%ld mods=%ld active=%d\n", keys[i].command, (long)code, (long)mods,
               registered[i] != NULL);
    }
    exit(0);
}

@interface Agent : NSObject <NSApplicationDelegate>
@property BOOL measuring;
@property (strong) NSStatusItem *item;
@property (strong) NSMenuItem *update;
@property (strong) NSTimer *resume;
@end

@implementation Agent
- (NSMenuItem *)add:(NSString *)title command:(NSString *)command to:(NSMenu *)menu {
    NSMenuItem *entry = [menu addItemWithTitle:title action:@selector(choose:) keyEquivalent:@""];
    entry.target = self;
    entry.representedObject = command;
    return entry;
}

- (void)buildMenu {
    NSMenu *menu = [NSMenu new];
    for (NSUInteger i = 0; i < KEY_COUNT; i++) {
        NSInteger code, mods;
        NSString *letter;
        current_key(i, &code, &mods, &letter);
        BOOL taken = (conflicts >> i) & 1;
        NSString *title = L(@(keys[i].title), @(keys[i].english));
        if (taken) title = [title stringByAppendingString:L(@"（快捷键被占用）", @" (shortcut taken)")];
        NSMenuItem *entry = [self add:title command:@(keys[i].command) to:menu];
        if (code >= 0 && !taken) {
            entry.keyEquivalent = letter;
            NSEventModifierFlags flags = 0;
            if (mods & cmdKey) flags |= NSEventModifierFlagCommand;
            if (mods & optionKey) flags |= NSEventModifierFlagOption;
            if (mods & controlKey) flags |= NSEventModifierFlagControl;
            if (mods & shiftKey) flags |= NSEventModifierFlagShift;
            entry.keyEquivalentModifierMask = flags;
        }
    }
    [menu addItem:NSMenuItem.separatorItem];
    [self add:L(@"设置…", @"Settings…") command:@"settings" to:menu];
    [self add:L(@"使用引导…", @"Getting Started…") command:@"welcome" to:menu];
    [menu addItem:NSMenuItem.separatorItem];
    self.update = [self add:@"" command:@"about" to:menu];
    [self showUpdate];
    [self add:L(@"关于 CaptureAnything", @"About CaptureAnything") command:@"about" to:menu];
    [menu addItemWithTitle:L(@"退出 CaptureAnything", @"Quit CaptureAnything") action:@selector(terminate:) keyEquivalent:@""];
    self.item.menu = menu;
}

/* 有新版本时只在菜单里多一行，不弹窗。 */
- (void)showUpdate {
    NSString *version = [NSUserDefaults.standardUserDefaults stringForKey:@CA_KEY_AVAILABLE_VERSION];
    NSString *mine = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    BOOL newer = version && mine && [version compare:mine options:NSNumericSearch] == NSOrderedDescending;
    self.update.hidden = !newer;
    if (newer) self.update.title = [NSString stringWithFormat:L(@"更新到 %@…", @"Update to %@…"), version];
}

- (void)reload:(NSNotification *)notification {
    [self.resume invalidate];
    self.resume = nil;
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
    register_hotkeys(YES);
    [self buildMenu];
}

/* 设置窗口录入快捷键时暂时放开；就算那边异常退出，20 秒后也会恢复。 */
- (void)suspend:(NSNotification *)notification {
    unregister_hotkeys();
    [self.resume invalidate];
    self.resume = [NSTimer scheduledTimerWithTimeInterval:20 target:self selector:@selector(reload:)
                                                 userInfo:nil repeats:NO];
}

- (void)updateFound:(NSNotification *)notification {
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
    [self showUpdate];
}

/* 联网放在 worker 里做，这里只决定要不要叫它起来。 */
- (void)checkUpdates {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults objectForKey:@CA_KEY_AUTO_UPDATE] && ![defaults boolForKey:@CA_KEY_AUTO_UPDATE]) return;
    NSDate *last = [defaults objectForKey:@CA_KEY_LAST_CHECK];
    if ([last isKindOfClass:NSDate.class] && -last.timeIntervalSinceNow < 20 * 3600) return;
    send_command("autoupdate");
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.item.button.image = status_icon();
    self.item.button.toolTip = @"CaptureAnything";
    register_hotkeys(!self.measuring);
    [self buildMenu];

    /* 启动阶段的临时分配还给系统。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        malloc_zone_pressure_relief(NULL, 0);
    });
    NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
    const struct { NSString *name; SEL action; } observed[] = {
        { @CA_NOTE_RELOAD, @selector(reload:) },
        { @CA_NOTE_SUSPEND, @selector(suspend:) },
        { @CA_NOTE_UPDATE, @selector(updateFound:) },
        /* 换语言就重建菜单。 */
        { @CA_NOTE_LANGUAGE, @selector(reload:) },
    };
    for (size_t i = 0; i < sizeof observed / sizeof observed[0]; i++)
        [center addObserver:self selector:observed[i].action name:observed[i].name object:nil
         suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    if (self.measuring) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            report_idle();
        });
        return;
    }
    /* 只有首次安装（引导还没走完或跳过）时弹出引导，其余启动一律安静。 */
    if (![NSUserDefaults.standardUserDefaults boolForKey:@CA_KEY_ONBOARDED]) send_command("welcome");
    [NSTimer scheduledTimerWithTimeInterval:90 target:self selector:@selector(checkUpdates) userInfo:nil repeats:NO];
    NSTimer *daily = [NSTimer scheduledTimerWithTimeInterval:6 * 3600 target:self selector:@selector(checkUpdates)
                                                    userInfo:nil repeats:YES];
    daily.tolerance = 600;
}

/* 从菜单退出时，让还开着的 worker 一起收尾退出（录屏会先存好文件）。 */
- (void)applicationWillTerminate:(NSNotification *)notification {
    if (worker_pipe >= 0 && kill(worker_pid, 0) == 0) (void)write(worker_pipe, "quit\n", 5);
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    send_command("library");
    return NO;
}

- (void)choose:(NSMenuItem *)sender {
    NSString *command = sender.representedObject;
    /* 等菜单收起再截屏，免得把菜单也截进去。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        send_command(command.UTF8String);
    });
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        BOOL measure = argc > 1 && strcmp(argv[1], "--measure-idle") == 0;

        char self_path[4096];
        uint32_t size = sizeof self_path;
        if (_NSGetExecutablePath(self_path, &size) != 0) return 1;
        char *slash = strrchr(self_path, '/');
        if (!slash) return 1;
        *slash = 0;
        snprintf(worker_path, sizeof worker_path, "%s/CaptureWorker", self_path);

        if (!measure) {
            char lock[1024];
            if (confstr(_CS_DARWIN_USER_TEMP_DIR, lock, sizeof lock) == 0) return 1;
            strlcat(lock, "com.serenbuild.CaptureAnything.lock", sizeof lock);
            int fd = open(lock, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
            if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB) != 0) return 0; /* 已在运行 */
        }

        signal(SIGPIPE, SIG_IGN);
        signal(SIGCHLD, SIG_IGN); /* 不留僵尸进程 */

        NSApplication *application = NSApplication.sharedApplication;
        application.activationPolicy = NSApplicationActivationPolicyAccessory;

        EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
        InstallEventHandler(GetApplicationEventTarget(), on_hotkey, 1, &spec, NULL, NULL);

        Agent *agent = [Agent new];
        agent.measuring = measure;
        application.delegate = agent;
        [application run];
    }
    return 0;
}
