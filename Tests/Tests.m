// SPDX-License-Identifier: GPL-3.0-only
#define KEYFILL_TEST 1
#include "../Sources/main.m"
#include <assert.h>

// 事件只进入本进程的测试回调，不进行实际锁屏或密码填入。
static void event(UInt32 kind, double time) {
    EventRef e;
    assert(CreateEvent(NULL, kEventClassKeyboard, kind, time, kEventAttributeUserEvent, &e) == noErr);
    hit(NULL, e, NULL);
    ReleaseEvent(e);
}
int main(void) {
    @autoreleasepool {
        assert(valid([@"012345" dataUsingEncoding:NSUTF8StringEncoding]));
        assert(!valid([@"12345" dataUsingEncoding:NSUTF8StringEncoding]));
        assert(!valid([@"12345a" dataUsingEncoding:NSUTF8StringEncoding]));
        assert(!valid([@"1234567" dataUsingEncoding:NSUTF8StringEncoding]));
        mapped = YES;
        dest = 10;
        event(kEventHotKeyPressed, 1);
        assert(fills == 0);
        event(kEventHotKeyReleased, 1.2);
        assert(fills == 1);
        event(kEventHotKeyPressed, 2);
        event(kEventHotKeyReleased, 2.7);
        assert(locks == 1 && fills == 1);
        event(kEventHotKeyPressed, 3);
        lockNow();
        event(kEventHotKeyReleased, 4);
        assert(locks == 2 && fills == 1);
        event(kEventHotKeyPressed, 5);
        dest = 11;
        event(kEventHotKeyReleased, 5.2);
        assert(fills == 1);
        paused = YES;
        event(kEventHotKeyPressed, 6);
        event(kEventHotKeyReleased, 6.2);
        assert(fills == 1);
        [history removeAllObjects];
        note(@"重复");
        note(@"重复");
        assert(history.count == 1);
        for (int i = 0; i < 45; i++)
            note([NSString stringWithFormat:@"状态%d", i]);
        assert(history.count == 40);
        assert([history.firstObject hasSuffix:@"状态44"]);
        assert([history.lastObject hasSuffix:@"状态5"]);
        puts("KeyFill tests passed");
    }
}
