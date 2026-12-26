#include <stdint.h>
#include <stddef.h>
typedef void (*Row)(void *, int64_t, int32_t, int32_t, const char *);
typedef void (*Payload)(void *, int32_t, const uint8_t *, size_t);
void *pa_open(const char *path);
void pa_close(void *db);
int32_t pa_save(void *db, int32_t kind, const uint8_t *bytes, size_t size, const char *title, int32_t limit);
int32_t pa_page(void *db, const char *query, int32_t offset, void *context, Row callback);
int32_t pa_read(void *db, int64_t id, void *context, Payload callback);
int32_t pa_edit(void *db, int32_t action, int64_t id, int32_t limit);
uint64_t pa_current(void);
uint64_t pa_peak(void);
int32_t pa_hotkey(uint16_t code, uint32_t modifiers, void (*onPress)(void));
int32_t pa_copy_bounded(const char *name, const char *flavor, size_t cap, void *context, Payload callback);
void pa_trim_if_needed(void);
