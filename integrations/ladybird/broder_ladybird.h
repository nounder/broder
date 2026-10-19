#ifndef BRODER_LADYBIRD_H
#define BRODER_LADYBIRD_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define BRODER_LADYBIRD_ABI 1
// All calls and callbacks occur on the AppKit main thread. Strings are UTF-8,
// borrowed until the next call/callback. create/destroy own the page; view is
// borrowed. destroy revokes events and completes pending find requests false.
enum broder_lb_event_kind {
    BRODER_LB_CHANGED = 0,
    BRODER_LB_NAVIGATION_STARTED = 1,
    BRODER_LB_NAVIGATION_FINISHED = 2,
    BRODER_LB_FULLSCREEN_CHANGED = 3,
    BRODER_LB_CLOSE_REQUESTED = 4,
    BRODER_LB_OPEN_URL = 5,
};
typedef void (*broder_lb_event)(void *, unsigned, const char *, bool, bool);
typedef void (*broder_lb_find_done)(void *, bool);
struct broder_lb_state {
    const char *url;
    const char *title;
    bool loading;
    bool can_go_back;
    bool can_go_forward;
    bool fullscreen;
    double zoom;
};
struct broder_lb_api {
    uint32_t abi_version;
    size_t struct_size;
    bool (*initialize)(const char *runtime_executable, const char *profile, char *error, size_t error_size);
    void *(*create)(void *context, broder_lb_event event);
    void (*destroy)(void *page);
    void *(*native_view)(void *page);
    struct broder_lb_state (*state)(void *page);
    bool (*load)(void *page, const char *url);
    void (*go)(void *page, bool forward);
    void (*reload)(void *page, bool bypass_cache);
    void (*stop)(void *page);
    void (*set_zoom)(void *page, double zoom);
    void (*set_active)(void *page, bool active);
    void (*find)(void *page, const char *text, bool backwards, void *context, broder_lb_find_done done);
};
const struct broder_lb_api *broder_ladybird_api(void);
#ifdef __cplusplus
}
#endif
#endif
