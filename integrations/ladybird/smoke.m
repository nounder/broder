// Runs real Ladybird in an unshown AppKit window, with a throwaway profile.
#import <AppKit/AppKit.h>
#include "broder_ladybird.h"
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

static const struct broder_lb_api *api;
static void *page;
static int stage;
static int result = 1;
static NSWindow *window;
static void finish(int code) {
    result = code;
    void *closing = page;
    page = NULL; // Cancellation may synchronously complete a pending find.
    if (closing) api->destroy(closing);
    [NSApp stop:nil];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint
                                modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                      subtype:0 data1:0 data2:0] atStart:NO];
}
static void found(void *context, bool match) {
    (void)context;
    if (!match) { fprintf(stderr, "Ladybird find did not match fixture text\n"); finish(1); return; }
    puts("PASS Ladybird: native view, JavaScript title, navigation, history, zoom, find, teardown");
    finish(0);
}
static void event(void *context, unsigned kind, const char *url, bool activate, bool new_window) {
    (void)context; (void)kind; (void)url; (void)activate; (void)new_window;
    if (!page) return;
    struct broder_lb_state state = api->state(page);
    if (state.loading) return;
    if (stage == 0 && strcmp(state.title, "Ladybird JavaScript fixture") == 0) {
        api->set_zoom(page, 1.5);
        if (api->state(page).zoom != 1.5) { finish(1); return; }
        stage = 1;
        api->load(page, "data:text/html,%3Ctitle%3ESecond%3C/title%3E%3Ch1%3ESecond%3C/h1%3E");
    } else if (stage == 1 && strcmp(state.title, "Second") == 0) {
        if (!state.can_go_back) { fprintf(stderr, "Missing Ladybird back history\n"); finish(1); return; }
        stage = 2;
        api->go(page, false);
    } else if (stage == 2 && strcmp(state.title, "Ladybird JavaScript fixture") == 0) {
        stage = 3;
        api->find(page, "Engine fixture", false, NULL, found);
    }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 4) { fprintf(stderr, "usage: smoke bridge.dylib Ladybird-executable temporary-profile\n"); return 2; }
        void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!library) { fprintf(stderr, "%s\n", dlerror()); return 1; }
        const struct broder_lb_api *(*get_api)(void) = dlsym(library, "broder_ladybird_api");
        if (!get_api || !(api = get_api()) || api->abi_version != BRODER_LADYBIRD_ABI || api->struct_size != sizeof(*api)) return 1;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        dispatch_async(dispatch_get_main_queue(), ^{
            char error[1024] = {0};
            if (!api->initialize(argv[2], argv[3], error, sizeof(error))) {
                fprintf(stderr, "Ladybird initialization: %s\n", error); finish(1); return;
            }
            page = api->create(NULL, event);
            if (!page) { finish(1); return; }
            window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 600)
                                                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            NSView *view = (__bridge NSView *)api->native_view(page);
            window.contentView = view;
            api->set_active(page, true);
            if (!api->load(page, "data:text/html,%3Ctitle%3EInitial%3C/title%3E%3Ch1%3EEngine%20fixture%3C/h1%3E%3Cscript%3Edocument.title='Ladybird%20JavaScript%20fixture'%3C/script%3E")) finish(1);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            fprintf(stderr, "Ladybird smoke timed out at stage %d\n", stage); finish(1);
        });
        [NSApp run];
        [window close];
        return result;
    }
}
