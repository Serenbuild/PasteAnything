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
static OSStatus pressed(EventHandlerCallRef next, EventRef event, void *data) {
    EventHotKeyID received;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                          NULL, sizeof(received), NULL, &received) != noErr ||
        received.signature != 0x50414E59) return eventNotHandledErr;
    if (handler) handler();
    return noErr;
}

int32_t pa_hotkey(int32_t choice, void (*onPress)(void)) {
    static EventHandlerRef installed;
    static UInt32 serial;
    EventTypeSpec key = { kEventClassKeyboard, kEventHotKeyPressed };
    if (!installed && InstallApplicationEventHandler(pressed, 1, &key, NULL, &installed) != noErr) return 0;
    EventHotKeyID id = {0x50414E59, ++serial};
    UInt32 flags = choice == 1 ? shiftKey | cmdKey : choice == 2 ? controlKey | cmdKey : controlKey | optionKey;
    EventHotKeyRef replacement;
    if (RegisterEventHotKey(kVK_ANSI_V, flags, id, GetApplicationEventTarget(), 0, &replacement) != noErr) return 0;
    if (current) UnregisterEventHotKey(current);
    current = replacement;
    handler = onPress;
    return 1;
}
