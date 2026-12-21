#include <Carbon/Carbon.h>
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <string.h>
extern CFTypeRef IOAVServiceCreateWithService(CFAllocatorRef, io_service_t);
extern IOReturn IOAVServiceCopyEDID(CFTypeRef, CFDataRef *);
extern IOReturn IOAVServiceWriteI2C(CFTypeRef, uint32_t, uint32_t, void *, uint32_t);
static CFTypeRef monitor(void) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"),
                                     &it))
        return NULL;
    io_object_t obj;
    CFTypeRef found = NULL;
    while ((obj = IOIteratorNext(it))) {
        CFTypeRef av = IOAVServiceCreateWithService(NULL, obj);
        IOObjectRelease(obj);
        if (!av)
            continue;
        CFDataRef d = NULL;
        IOAVServiceCopyEDID(av, &d);
        // Use the EDID manufacturer and product only. Never compare serial numbers.
        int match = d && CFDataGetLength(d) >= 128 &&
                    !memcmp(CFDataGetBytePtr(d) + 8, "\x1e\x6d\x6e\x77", 4);
        if (d)
            CFRelease(d);
        if (match) {
            if (found) {
                CFRelease(found);
                CFRelease(av);
                found = NULL;
                break;
            }
            found = av;
        } else
            CFRelease(av);
    }
    IOObjectRelease(it);
    return found;
}
static int sendInput(unsigned n, int dry) {
    if (n != 1 && n != 2)
        return 1;
    // LG vendor-specific DDC source 0x50, VCP 0xf4.
    unsigned char p[] = {0x84, 0x03, 0xf4, 0, 0x8f + n, 0x6e ^ 0x50};
    for (int i = 0; i < 5; i++)
        p[5] ^= p[i];
    CFTypeRef av = monitor();
    if (!av) {
        fprintf(stderr, "LG unavailable\n");
        return 1;
    }
    int status = 0;
    if (!dry)
        status = IOAVServiceWriteI2C(av, 0x37, 0x50, p, sizeof p);
    fprintf(stderr, "HDMI %u %s %02x checksum %02x status %x\n", n, dry ? "dry-run" : "sent", p[4],
            p[5], status);
    CFRelease(av);
    return status;
}
#import <Cocoa/Cocoa.h>
#import <IOKit/hid/IOHIDManager.h>
#import <ServiceManagement/ServiceManagement.h>

// Easy-Switch channels are one-based in the UI and zero-based on the wire.
static int channel(int hdmi) { return 4 - hdmi; }
static IOHIDDeviceRef mouse(void) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &it))
        return NULL;
    io_service_t svc;
    IOHIDDeviceRef found = NULL;
    while ((svc = IOIteratorNext(it))) {
        NSNumber *vendor =
            CFBridgingRelease(IORegistryEntryCreateCFProperty(svc, CFSTR("VendorID"), NULL, 0));
        NSNumber *product =
            CFBridgingRelease(IORegistryEntryCreateCFProperty(svc, CFSTR("ProductID"), NULL, 0));
        if (vendor.intValue == 0x046d && product.intValue == 0xb034) {
            NSArray *pairs = CFBridgingRelease(
                IORegistryEntryCreateCFProperty(svc, CFSTR("DeviceUsagePairs"), NULL, 0));
            for (NSDictionary *pair in pairs) {
                if ([pair[@"DeviceUsagePage"] intValue] == 65347 &&
                    [pair[@"DeviceUsage"] intValue] == 514) {
                    found = IOHIDDeviceCreate(NULL, svc);
                    break;
                }
            }
        }
        IOObjectRelease(svc);
        if (found)
            break;
    }
    IOObjectRelease(it);
    return found;
}
typedef struct {
    uint8_t feature, answer[20];
    bool done;
} Reply;
static void receive(void *context, IOReturn status, void *sender, IOHIDReportType type,
                    uint32_t rid, uint8_t *data, CFIndex length) {
    Reply *r = context;
    if (status || rid != 17)
        return;
    if (length == 20 && data[0] == 17) {
        data++;
        length--;
    }
    if (length < 5 || data[1] != r->feature || data[2] != 0x0b)
        return;
    memcpy(r->answer, data + 3, MIN(length - 3, 16));
    r->done = true;
}
// Query HID++ root for ChangeHost (0x1814), then read its host information.
static int query(IOHIDDeviceRef dev, Reply *r, uint8_t feature) {
    *r = (Reply){.feature = feature};
    uint8_t report[20] = {17, 255, feature, 0x0b, feature ? 0 : 0x18, feature ? 0 : 0x14};
    IOReturn rc = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 17, report, sizeof report);
    if (rc)
        return rc;
    double end = CFAbsoluteTimeGetCurrent() + 0.45;
    while (!r->done && CFAbsoluteTimeGetCurrent() < end)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true);
    return r->done ? 0 : -1;
}
static NSString *moveMouse(int target) {
    IOHIDDeviceRef dev = mouse();
    if (!dev)
        return @"마우스 연결 없음";
    int rc = IOHIDDeviceOpen(dev, 0);
    if (rc) {
        CFRelease(dev);
        return [NSString stringWithFormat:@"마우스 접근 실패 · %x", rc];
    }
    Reply r = {0};
    uint8_t buf[512] = {0};
    IOHIDDeviceRegisterInputReportCallback(dev, buf, sizeof buf, receive, &r);
    IOHIDDeviceScheduleWithRunLoop(dev, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    rc = query(dev, &r, 0);
    uint8_t index = r.answer[0];
    if (!rc && index)
        rc = query(dev, &r, index);
    int count = r.answer[0], current = r.answer[1] + 1;
    NSString *msg;
    if (rc || !index || count != 3 || current > 3)
        msg = @"마우스 응답 확인 필요";
    else if (!target || target == current)
        msg = [NSString stringWithFormat:@"마우스 %d번 연결", current];
    else if (target == 2 || target == 3) {
        uint8_t cmd[20] = {17, 255, index, 0x1b, target - 1};
        rc = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 17, cmd, sizeof cmd);
        msg = rc ? @"마우스 전환 실패" : [NSString stringWithFormat:@"마우스 %d번 요청", target];
    } else
        msg = @"잘못된 채널";
    IOHIDDeviceUnscheduleFromRunLoop(dev, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    IOHIDDeviceRegisterInputReportCallback(dev, buf, sizeof buf, NULL, NULL);
    IOHIDDeviceClose(dev, 0);
    CFRelease(dev);
    return msg;
}
@interface App : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property(strong) NSStatusItem *item;
@property(copy) NSString *last;
@property BOOL busy, conflict;
- (void)run:(int)tag;
@end
static App *app;
static EventHotKeyRef refs[2];
static OSStatus press(EventHandlerCallRef h, EventRef e, void *data) {
    EventHotKeyID key;
    if (GetEventParameter(e, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof key, NULL,
                          &key) ||
        key.signature != 'LGhd')
        return eventNotHandledErr;
    [app run:key.id];
    return noErr;
}
static NSUserDefaults *prefs;
static void line(NSMenu *m, NSString *title, NSInteger tag) {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title
                                                action:tag ? @selector(choose:) : NULL
                                         keyEquivalent:@""];
    it.target = app;
    it.tag = tag;
    [m addItem:it];
}
static void sep(NSMenu *m) { [m addItem:[NSMenuItem separatorItem]]; }
static BOOL allowed(void) { return CGPreflightListenEventAccess(); }
static BOOL linked(void) { return ![prefs boolForKey:@"screenOnly"]; }
static BOOL needsGuide(BOOL permission, BOOL wantsMouse, BOOL seen) {
    return !permission && wantsMouse && !seen;
}
static NSAlert *permissionGuide(void) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"화면과 마우스를 함께 전환할까요?";
    alert.informativeText =
        @"MX Master 3S의 채널을 읽고 바꾸려면 각 Mac에서 입력 모니터링을 허용해야 합니다. TwinPort는 키 입력을 기록하지 않습니다.\n\n"
        @"1. 시스템 설정 → 개인정보 보호 및 보안 → 입력 모니터링에서 TwinPort를 켜세요.\n"
        @"2. 목록에 없으면 + 버튼으로 실행 중인 TwinPort.app을 추가하세요.\n"
        @"3. ‘종료 및 다시 열기’를 선택하거나 앱을 다시 실행하세요.\n\n"
        @"권한 없이도 HDMI 전환은 가능합니다. 나중에 메뉴 막대의 TwinPort에서 설정을 바꿀 수 있습니다.";
    [alert addButtonWithTitle:@"입력 모니터링 설정 열기"];
    [alert addButtonWithTitle:@"화면만 사용"];
    [alert addButtonWithTitle:@"나중에"].keyEquivalent = @"\033";
    return alert;
}
@implementation App
- (void)showGuide {
    if (allowed()) {
        [self run:30];
        return;
    }
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse result = [permissionGuide() runModal];
    [prefs setBool:YES forKey:@"guideSeen"];
    if (result == NSAlertSecondButtonReturn) {
        [prefs setBool:YES forKey:@"screenOnly"];
        self.last = @"화면만 전환하도록 설정됨";
    } else if (result == NSAlertFirstButtonReturn) {
        [prefs setBool:NO forKey:@"screenOnly"];
        CGRequestListenEventAccess();
        if (!allowed()) {
            NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"];
            if (![NSWorkspace.sharedWorkspace openURL:url])
                self.last = @"시스템 설정에서 입력 모니터링을 열어 주세요";
        } else {
            [self run:30];
        }
    }
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    prefs = NSUserDefaults.standardUserDefaults;
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.item.button.image =
        [NSImage imageWithSystemSymbolName:@"rectangle.2.swap" accessibilityDescription:@"TwinPort"]
            ?: [NSImage imageWithSystemSymbolName:@"display" accessibilityDescription:@"TwinPort"];
    self.item.button.toolTip = @"TwinPort · 화면 및 마우스 전환";
    NSMenu *m = [[NSMenu alloc] initWithTitle:@"TwinPort"];
    m.delegate = self;
    m.autoenablesItems = NO;
    self.item.menu = m;
    EventTypeSpec event = {kEventClassKeyboard, kEventHotKeyPressed};
    self.conflict = InstallApplicationEventHandler(press, 1, &event, NULL, NULL) != 0;
    for (unsigned n = 1; n <= 2; n++) {
        EventHotKeyID key = {'LGhd', n};
        OSStatus err =
            RegisterEventHotKey(n == 1 ? kVK_ANSI_1 : kVK_ANSI_2, cmdKey | shiftKey | controlKey,
                                key, GetApplicationEventTarget(), 0, &refs[n - 1]);
        if (err)
            self.conflict = YES;
        fprintf(stderr, "hotkey %u = %d\n", n, err);
    }
    [self menuNeedsUpdate:m];
    fprintf(stderr, "TwinPort ready icon=%d permission=%d menu=%ld\n",
            self.item.button.image != nil, allowed(), (long)m.numberOfItems);
    fflush(stderr);
    if (allowed() && linked())
        [self run:30];
    else if (needsGuide(allowed(), linked(), [prefs boolForKey:@"guideSeen"]))
        dispatch_async(dispatch_get_main_queue(), ^{ [self showGuide]; });
}
- (void)menuNeedsUpdate:(NSMenu *)m {
    [m removeAllItems];
    line(m, @"TwinPort   ·   LG 32GP850", 0);
    line(m, self.busy ? @"전환 중…" : self.last ?: @"단축키 또는 메뉴로 전환", 0);
    if (self.conflict)
        line(m, @"단축키 충돌 · 메뉴 사용 가능", 0);
    sep(m);
    line(m, @"Mac A          HDMI 1        ⌃⇧⌘1", 1);
    line(m, @"키보드 2   ·   마우스 3", 0);
    line(m, @"Mac B          HDMI 2        ⌃⇧⌘2", 2);
    line(m, @"키보드 3   ·   마우스 2", 0);
    sep(m);
    line(m, @"마우스 함께 전환", 40);
    m.itemArray.lastObject.state = linked() && allowed();
    if (allowed())
        line(m, @"입력 모니터링 허용됨", 0);
    else
        line(m, @"입력 모니터링 설정 안내…", 41);
    line(m, @"마우스 채널 확인", 30);
    NSMenu *sub = [[NSMenu alloc] initWithTitle:@"개별 전환"];
    line(sub, @"화면만 · HDMI 1", 11);
    line(sub, @"화면만 · HDMI 2", 12);
    sep(sub);
    line(sub, @"마우스만 · 3번 (Mac A)", 21);
    line(sub, @"마우스만 · 2번 (Mac B)", 22);
    line(m, @"개별 전환", 0);
    m.itemArray.lastObject.submenu = sub;
    sep(m);
    line(m, @"로그인 시 실행", 42);
    m.itemArray.lastObject.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
    line(m, @"TwinPort 종료", 43);
    for (NSMenuItem *i in m.itemArray)
        if (!i.tag && !i.submenu)
            i.enabled = NO;
}
- (void)choose:(NSMenuItem *)it {
    switch (it.tag) {
    case 40:
        if (!allowed()) {
            [self showGuide];
        } else {
            [prefs setBool:linked() forKey:@"screenOnly"];
            self.last = linked() ? @"마우스 함께 전환" : @"화면만 전환";
        }
        break;
    case 41:
        [self showGuide];
        break;
    case 42: {
        SMAppService *svc = SMAppService.mainAppService;
        NSError *err = nil;
        if (svc.status == SMAppServiceStatusEnabled)
            [svc unregisterAndReturnError:&err];
        else if (svc.status == SMAppServiceStatusRequiresApproval)
            [SMAppService openSystemSettingsLoginItems];
        else
            [svc registerAndReturnError:&err];
        if (err)
            self.last = err.localizedDescription;
        break;
    }
    case 43:
        [NSApp terminate:nil];
        break;
    default:
        [self run:(int)it.tag];
    }
}
- (void)run:(int)tag {
    if (self.busy)
        return;
    if (tag >= 20 && !allowed()) {
        [self showGuide];
        return;
    }
    BOOL screen = tag < 20, useMouse = tag >= 20 || (tag < 10 && linked()), permission = allowed();
    int n = tag % 10;
    self.busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSMutableArray *parts = [NSMutableArray array];
      BOOL failed = screen && sendInput(n, 0);
      if (screen)
          [parts addObject:failed ? @"화면 전환 실패"
                                  : [NSString stringWithFormat:@"HDMI %d 요청", n]];
      if (useMouse && !failed)
          [parts addObject:permission ? moveMouse(n ? channel(n) : 0) : @"입력 모니터링 필요"];
      NSString *msg = [parts componentsJoinedByString:@" · "];
      fprintf(stderr, "%s\n", msg.UTF8String);
      dispatch_async(dispatch_get_main_queue(), ^{
        self.busy = NO;
        self.last = msg;
        self.item.button.toolTip = msg;
      });
    });
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--check")) {
            if (channel(1) != 3 || channel(2) != 2)
                return 1;
            IOHIDDeviceRef dev = mouse();
            fprintf(stderr, "MX=%d permission=%d\n", dev != NULL, allowed());
            if (dev)
                CFRelease(dev);
            return sendInput(1, 1) | sendInput(2, 1);
        }
        [NSApplication sharedApplication];
        app = [App new];
        NSApp.delegate = app;
        [NSApp run];
        return 0;
    }
}
