#include "Core.h"
#include <libproc.h>
#include <unistd.h>
#include <Carbon/Carbon.h>
#include <mach/mach.h>
#include <sys/resource.h>

uint64_t pa_current(void) {
    task_vm_info_data_t v = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&v, &count) != KERN_SUCCESS) return 0;
    return v.phys_footprint;
}
uint64_t pa_peak(void) {
    struct rusage_info_v4 usage = {0};
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&usage)) return 0;
    return usage.ri_lifetime_max_phys_footprint;
}

static void (*handler)(void);
static EventHotKeyRef current;
static UInt32 currentID;
static OSStatus pressed(EventHandlerCallRef next, EventRef event, void *data) {
    EventHotKeyID received;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                          NULL, sizeof(received), NULL, &received) != noErr ||
        received.signature != 0x50414E59 || received.id != currentID) return eventNotHandledErr;
    if (handler) handler();
    return noErr;
}

int32_t pa_hotkey(uint16_t code, uint32_t modifiers, void (*onPress)(void)) {
    static EventHandlerRef installed;
    static UInt32 serial;
    EventTypeSpec key = { kEventClassKeyboard, kEventHotKeyPressed };
    if (!installed && InstallApplicationEventHandler(pressed, 1, &key, NULL, &installed) != noErr) return 0;
    EventHotKeyID id = {0x50414E59, ++serial};
    // Match NSEvent.ModifierFlags without importing AppKit into this C bridge.
    UInt32 flags = 0;
    if (modifiers & (1u << 17)) flags |= shiftKey;
    if (modifiers & (1u << 18)) flags |= controlKey;
    if (modifiers & (1u << 19)) flags |= optionKey;
    if (modifiers & (1u << 20)) flags |= cmdKey;
    // macOS can reserve symbolic shortcuts even when registration would succeed.
    CFArrayRef bindings = NULL;
    if (CopySymbolicHotKeys(&bindings) == noErr && bindings) {
        bool conflict = false;
        for (CFIndex i = 0; i < CFArrayGetCount(bindings); ++i) {
            CFDictionaryRef binding = CFArrayGetValueAtIndex(bindings, i);
            if (CFDictionaryGetValue(binding, kHISymbolicHotKeyEnabled) != kCFBooleanTrue) continue;
            CFNumberRef keyCode = CFDictionaryGetValue(binding, kHISymbolicHotKeyCode);
            CFNumberRef mask = CFDictionaryGetValue(binding, kHISymbolicHotKeyModifiers);
            int32_t k, m;
            if (keyCode && mask && CFNumberGetValue(keyCode, kCFNumberSInt32Type, &k) &&
                CFNumberGetValue(mask, kCFNumberSInt32Type, &m) && k == code && (UInt32)m == flags) {
                conflict = true;
                break;
            }
        }
        CFRelease(bindings);
        if (conflict) return 0;
    }
    EventHotKeyRef replacement;
    if (RegisterEventHotKey(code, flags, id, GetApplicationEventTarget(), kEventHotKeyExclusive, &replacement) != noErr) return 0;
    if (current && UnregisterEventHotKey(current) != noErr) {
        UnregisterEventHotKey(replacement);
        return 0;
    }
    currentID = id.id;
    current = replacement;
    handler = onPress;
    return 1;
}

// Inspect the native flavor before bridging into Swift Data. Only copy accepted bytes.
// Return -1 for oversize and 0 for an inaccessible or changed pasteboard.
int32_t pa_copy_bounded(const char *name, const char *flavor, size_t cap, void *context, Payload callback) {
    CFStringRef key = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    CFStringRef type = CFStringCreateWithCString(NULL, flavor, kCFStringEncodingUTF8);
    PasteboardRef board = NULL;
    PasteboardItemID item = NULL;
    CFDataRef bytes = NULL;
    int32_t status = 0;
    if (key && type && PasteboardCreate(name[0] ? key : kPasteboardClipboard, &board) == noErr && board) {
        PasteboardSynchronize(board);
        if (PasteboardGetItemIdentifier(board, 1, &item) == noErr &&
            PasteboardCopyItemFlavorData(board, item, type, &bytes) == noErr && bytes) {
            CFIndex n = CFDataGetLength(bytes);
            if (n > (CFIndex)cap) status = -1;
            else if (n > 0) {
                callback(context, 0, CFDataGetBytePtr(bytes), n);
                status = 1;
            }
        }
    }
    if (bytes) CFRelease(bytes);
    if (board) CFRelease(board);
    if (type) CFRelease(type);
    if (key) CFRelease(key);
    return status;
}

#include <malloc/malloc.h>
// Only ask the allocator to discard idle pages when approaching the footprint budget.
void pa_trim_if_needed(void) {
    if (pa_current() > 15000000) malloc_zone_pressure_relief(NULL, 0);
}
