#ifndef TOUCH_BRIDGE_H
#define TOUCH_BRIDGE_H
#include <stdbool.h>
#include <stdint.h>
#include <CoreGraphics/CoreGraphics.h>

// Isolated adapter for the private MultitouchSupport framework.
// Everything is resolved with dlsym; if any symbol or sanity check fails the provider stays off.

#define TB_MAX_CONTACTS 16
#define TB_MAX_DEVICES 16

typedef struct {
    int32_t identifier;
    int32_t state;      // 1 starting 2 hover 3 making 4 touching 5 breaking 6 lingering 7 out of range
    float x, y;         // normalized, origin at the bottom left as the hardware reports it
    float size;
} TBContact;

typedef struct {
    uint64_t deviceID;  // ephemeral use only, never persisted
    int32_t widthHundredthsMM, heightHundredthsMM;
    int32_t familyID;
    bool builtIn;
} TBDeviceInfo;

typedef enum {
    TB_OK = 0,
    TB_NO_FRAMEWORK = 1,
    TB_MISSING_SYMBOL = 2,
    TB_NO_DEVICE = 3,
    TB_START_FAILED = 4,
} TBStatus;

/// Called on a private framework thread. `contacts` is only valid during the call.
/// `count` is -1 when the frame failed validation and must be treated as a cancellation.
typedef void (*TBFrameHandler)(uint64_t deviceID, const TBContact *contacts, int32_t count, double timestamp, void *context);

TBStatus tb_load(void);
const char *tb_missing_symbol(void);
/// Enumerates devices, registers and starts them. Idempotent: a running session is stopped first.
TBStatus tb_start(TBFrameHandler handler, void *context);
/// Unregisters, stops and drains. After return the handler is never invoked again.
void tb_stop(void);
int32_t tb_devices(TBDeviceInfo *out, int32_t capacity);
/// Pure validator, exported so tests can feed malformed records.
/// `raw` must hold `count` 96 byte records. Returns the copied count or -1.
int32_t tb_copy_contacts(const void *raw, int32_t count, TBContact *out);
uint32_t tb_record_stride(void);

// Other private system services used by actions. Every call reports whether it was possible.
bool sb_display_can_change(CGDirectDisplayID display);
bool sb_display_get(CGDirectDisplayID display, float *value);
bool sb_display_set(CGDirectDisplayID display, float value);
bool sb_keyboard_available(void);
bool sb_keyboard_get(float *value);
bool sb_keyboard_set(float value);
bool sb_dock_available(void);
bool sb_dock_notify(const char *name);
bool sb_lock_available(void);
bool sb_lock_screen(void);
#endif
