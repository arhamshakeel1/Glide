#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import "TouchBridge.h"

static void *display_symbol(const char *name) {
    static void *h; static dispatch_once_t once;
    dispatch_once(&once, ^{ h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY); });
    return h ? dlsym(h, name) : NULL;
}
bool sb_display_can_change(CGDirectDisplayID d) {
    bool (*f)(CGDirectDisplayID) = display_symbol("DisplayServicesCanChangeBrightness");
    return f && display_symbol("DisplayServicesSetBrightness") && f(d);
}
bool sb_display_get(CGDirectDisplayID d, float *v) {
    int (*f)(CGDirectDisplayID, float *) = display_symbol("DisplayServicesGetBrightness");
    return f && f(d, v) == 0 && isfinite(*v);
}
bool sb_display_set(CGDirectDisplayID d, float v) {
    int (*f)(CGDirectDisplayID, float) = display_symbol("DisplayServicesSetBrightness");
    if (!f || !sb_display_can_change(d) || !isfinite(v)) return false;
    return f(d, fminf(fmaxf(v, 0), 1)) == 0;
}

static id keyboardClient; static unsigned long long keyboardID;
static bool keyboard_ready(void) {
    static dispatch_once_t once; static bool ok;
    dispatch_once(&once, ^{
        if (!dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)) return;
        Class c = NSClassFromString(@"KeyboardBrightnessClient");
        id client = [c new];
        SEL ids = NSSelectorFromString(@"copyKeyboardBacklightIDs");
        if (![client respondsToSelector:ids] || ![client respondsToSelector:NSSelectorFromString(@"brightnessForKeyboard:")] ||
            ![client respondsToSelector:NSSelectorFromString(@"setBrightness:forKeyboard:")]) return;
        NSArray *list = ((NSArray *(*)(id, SEL))[client methodForSelector:ids])(client, ids);
        if (![list isKindOfClass:NSArray.class] || list.count == 0 || ![list.firstObject respondsToSelector:@selector(unsignedLongLongValue)]) return;
        keyboardID = [list.firstObject unsignedLongLongValue];
        keyboardClient = client;
        ok = true;
    });
    return ok;
}
bool sb_keyboard_available(void) { return keyboard_ready(); }
bool sb_keyboard_get(float *v) {
    if (!keyboard_ready()) return false;
    SEL s = NSSelectorFromString(@"brightnessForKeyboard:");
    *v = ((float (*)(id, SEL, unsigned long long))[keyboardClient methodForSelector:s])(keyboardClient, s, keyboardID);
    return isfinite(*v) && *v >= 0;
}
bool sb_keyboard_set(float v) {
    if (!keyboard_ready() || !isfinite(v)) return false;
    SEL s = NSSelectorFromString(@"setBrightness:forKeyboard:");
    ((BOOL (*)(id, SEL, float, unsigned long long))[keyboardClient methodForSelector:s])(keyboardClient, s, fminf(fmaxf(v, 0), 1), keyboardID);
    return true;
}

static int (*dock_symbol(void))(CFStringRef, int) { return dlsym(RTLD_DEFAULT, "CoreDockSendNotification"); }
bool sb_dock_available(void) { dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY); return dock_symbol() != NULL; }
bool sb_dock_notify(const char *name) {
    if (!sb_dock_available()) return false;
    dock_symbol()((__bridge CFStringRef)@(name), 0);
    return true;
}
static void *lock_symbol(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY);
    return h ? dlsym(h, "SACLockScreenImmediate") : NULL;
}
bool sb_lock_available(void) { return lock_symbol() != NULL; }
bool sb_lock_screen(void) { int (*f)(void) = lock_symbol(); return f && f() == 0; }
