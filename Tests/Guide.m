#define main twinPortMain
#import "../Sources/TwinPort.m"
#undef main
#include <assert.h>

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        for (int flags = 0; flags < 8; flags++) {
            BOOL permission = !!(flags & 1), mouseEnabled = !!(flags & 2), seen = !!(flags & 4);
            assert(needsGuide(permission, mouseEnabled, seen) == (flags == 2));
        }
        NSAlert *guide = permissionGuide();
        assert(guide.buttons.count == 3);
        assert([guide.buttons[0].title containsString:@"설정"]);
        assert([guide.buttons[1].title containsString:@"화면만"]);
        assert([guide.buttons[2].keyEquivalent isEqualToString:@"\033"]);
        assert([guide.informativeText containsString:@"각 Mac"]);
        NSLog(@"Permission guide tests passed");
        return 0;
    }
}
