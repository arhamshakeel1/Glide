#include "TouchBridge.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <stddef.h>
#include <string.h>
#include <unistd.h>

typedef void *MTDeviceRef;
typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position, velocity; } MTVector;
// Layout checked against live frames on macOS 27.3 arm64 (see docs/ARCHITECTURE.md).
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier, state, fingerID, handID;
    MTVector normalized;
    float total, pressure, angle, majorAxis, minorAxis;
    MTVector absolute;
    int32_t reserved14, reserved15;
    float density;
} MTTouch;
_Static_assert(sizeof(MTTouch) == 96, "unexpected MTTouch stride");
_Static_assert(offsetof(MTTouch, timestamp) == 8, "timestamp offset");
_Static_assert(offsetof(MTTouch, identifier) == 16, "identifier offset");
_Static_assert(offsetof(MTTouch, normalized) == 32, "position offset");
_Static_assert(offsetof(MTTouch, total) == 48, "size offset");

typedef void (*MTFrameCallback)(MTDeviceRef, const void *, int32_t, double, int32_t, void *);
static struct {
    CFArrayRef (*createList)(void);
    int32_t (*start)(MTDeviceRef, int32_t);
    int32_t (*stop)(MTDeviceRef);
    bool (*isBuiltIn)(MTDeviceRef);
    int32_t (*getID)(MTDeviceRef, uint64_t *);
    int32_t (*getSurface)(MTDeviceRef, int32_t *, int32_t *);
    int32_t (*getFamily)(MTDeviceRef, int32_t *);
    bool (*registerFrames)(MTDeviceRef, MTFrameCallback, void *);
    void (*unregisterFrames)(MTDeviceRef, MTFrameCallback);
} mt;

static TBStatus loadStatus = TB_NO_FRAMEWORK;
static const char *missing = "";

static void load_once(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY | RTLD_LOCAL);
    if (!h) return;
#define NEED(field, name) do { *(void **)&mt.field = dlsym(h, name); if (!mt.field) { missing = name; loadStatus = TB_MISSING_SYMBOL; return; } } while (0)
    NEED(createList, "MTDeviceCreateList");
    NEED(start, "MTDeviceStart");
    NEED(stop, "MTDeviceStop");
    NEED(isBuiltIn, "MTDeviceIsBuiltIn");
    NEED(getID, "MTDeviceGetDeviceID");
    NEED(getSurface, "MTDeviceGetSensorSurfaceDimensions");
    NEED(getFamily, "MTDeviceGetFamilyID");
    NEED(registerFrames, "MTRegisterContactFrameCallbackWithRefcon");
    NEED(unregisterFrames, "MTUnregisterContactFrameCallback");
    loadStatus = TB_OK;
}

#include <dispatch/dispatch.h>
TBStatus tb_load(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ load_once(); });
    return loadStatus;
}
const char *tb_missing_symbol(void) { return missing; }
uint32_t tb_record_stride(void) { return (uint32_t)sizeof(MTTouch); }

// The refcon is a session number plus slot, never a pointer, so a late callback cannot
// dereference freed memory.
static struct { MTDeviceRef ref; TBDeviceInfo info; } slots[TB_MAX_DEVICES];
static int slotCount = 0;
static CFArrayRef deviceList = NULL;               // retains the devices while the session runs
static _Atomic uintptr_t liveSession = 0;          // 0 means stopped
static uintptr_t sessionCounter = 0;
static _Atomic int inFlight = 0;
static TBFrameHandler liveHandler = NULL;
static void *liveContext = NULL;
static os_unfair_lock controlLock = OS_UNFAIR_LOCK_INIT;
static bool halted = false;                        // devices were told to stop, but a callback hadn't finished

int32_t tb_copy_contacts(const void *raw, int32_t count, TBContact *out) {
    if (count == 0) return 0;
    if (!raw || count < 0 || count > TB_MAX_CONTACTS) return -1;
    const uint8_t *bytes = raw;
    for (int32_t i = 0; i < count; i++) {
        MTTouch t;
        memcpy(&t, bytes + (size_t)i * sizeof(MTTouch), sizeof t);
        float x = t.normalized.position.x, y = t.normalized.position.y;
        if (!isfinite(x) || !isfinite(y) || x < -0.25f || x > 1.25f || y < -0.25f || y > 1.25f) return -1;
        if (t.state < 0 || t.state > 7) return -1;
        out[i] = (TBContact){ t.identifier, t.state, fminf(fmaxf(x, 0), 1), fminf(fmaxf(y, 0), 1),
                              isfinite(t.total) ? t.total : 0 };
    }
    return count;
}

static void on_frame(MTDeviceRef device, const void *touches, int32_t count, double ts, int32_t frame, void *refcon) {
    (void)device; (void)frame;
    atomic_fetch_add(&inFlight, 1);
    uintptr_t token = (uintptr_t)refcon;
    int slot = (int)(token & 0xff);
    if (token >> 8 == atomic_load(&liveSession) && slot < slotCount) {
        TBContact copy[TB_MAX_CONTACTS];
        int32_t n = tb_copy_contacts(touches, count, copy);
        if (!isfinite(ts)) n = -1;
        liveHandler(slots[slot].info.deviceID, copy, n, ts, liveContext);
    }
    atomic_fetch_sub(&inFlight, 1);
}

/// False when a callback is still running after a generous wait. Everything is then kept rather than freed under it.
static bool stop_locked(void) {
    if (!deviceList) return true;
    atomic_store(&liveSession, 0);
    if (!halted) {      // once per session, even when the first attempt couldn't drain
        for (int i = 0; i < slotCount; i++) {
            mt.unregisterFrames(slots[i].ref, on_frame);
            mt.stop(slots[i].ref);
        }
        halted = true;
    }
    // Bounded drain. The handler never blocks, so this normally exits at once.
    for (int i = 0; i < 200 && atomic_load(&inFlight) > 0; i++) usleep(500);
    if (atomic_load(&inFlight) > 0) return false;
    slotCount = 0;
    CFRelease(deviceList);
    deviceList = NULL;
    halted = false;
    return true;
}

void tb_stop(void) {
    os_unfair_lock_lock(&controlLock);
    stop_locked();
    os_unfair_lock_unlock(&controlLock);
}

TBStatus tb_start(TBFrameHandler handler, void *context) {
    TBStatus status = tb_load();
    if (status != TB_OK) return status;
    os_unfair_lock_lock(&controlLock);
    if (!stop_locked()) { os_unfair_lock_unlock(&controlLock); return TB_START_FAILED; }
    CFArrayRef list = mt.createList();
    CFIndex n = list ? CFArrayGetCount(list) : 0;
    if (n <= 0) {
        if (list) CFRelease(list);
        os_unfair_lock_unlock(&controlLock);
        return TB_NO_DEVICE;
    }
    if (n > TB_MAX_DEVICES) n = TB_MAX_DEVICES;
    deviceList = list;
    liveHandler = handler;
    liveContext = context;
    int used = 0;
    for (CFIndex i = 0; i < n; i++) {
        MTDeviceRef d = (MTDeviceRef)CFArrayGetValueAtIndex(list, i);
        TBDeviceInfo info = {0};
        if (!d || mt.getID(d, &info.deviceID) != 0 || info.deviceID == 0) continue;
        mt.getSurface(d, &info.widthHundredthsMM, &info.heightHundredthsMM);
        mt.getFamily(d, &info.familyID);
        info.builtIn = mt.isBuiltIn(d);
        // Reject surfaces that cannot be a trackpad (a Touch Bar is ~10 mm tall, a Magic Mouse ~50 mm wide).
        if (info.widthHundredthsMM < 7000 || info.heightHundredthsMM < 4000) continue;
        bool listed = false;
        for (int k = 0; k < used; k++) if (slots[k].info.deviceID == info.deviceID) listed = true;
        if (listed) continue;
        slots[used].ref = d;
        slots[used].info = info;
        used++;
    }
    slotCount = used;
    uintptr_t session = ++sessionCounter;
    atomic_store(&liveSession, session);
    int started = 0;
    for (int i = 0; i < used; i++) {
        if (!mt.registerFrames(slots[i].ref, on_frame, (void *)((session << 8) | (uintptr_t)i))) continue;
        if (mt.start(slots[i].ref, 0) == 0) started++;
    }
    if (used == 0 || started == 0) {
        stop_locked();
        os_unfair_lock_unlock(&controlLock);
        return used == 0 ? TB_NO_DEVICE : TB_START_FAILED;
    }
    os_unfair_lock_unlock(&controlLock);
    return TB_OK;
}

int32_t tb_devices(TBDeviceInfo *out, int32_t capacity) {
    os_unfair_lock_lock(&controlLock);
    int32_t n = slotCount < capacity ? slotCount : capacity;
    for (int32_t i = 0; i < n; i++) out[i] = slots[i].info;
    os_unfair_lock_unlock(&controlLock);
    return n;
}
