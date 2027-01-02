// Small block-ABI boundary, like mindware/zig/mac/bridge.m. All browser policy
// and UI live in Zig; this file only adapts Objective-C completion blocks.
#import <WebKit/WebKit.h>
@interface WKWebView (OrigamiPresentation)
@property (nonatomic, setter=_setObservedRenderingProgressEvents:) NSUInteger _observedRenderingProgressEvents;
- (void)_doAfterNextPresentationUpdate:(void (^)(void))block;
@end

extern void origami_page_presented(void *web, void *navigation);
void origami_present_page(WKWebView *web, WKNavigation *navigation) {
    if (web.alphaValue != 0 || !web._observedRenderingProgressEvents) return;
    web._observedRenderingProgressEvents = 0;
    __weak WKWebView *weakWeb = web;
    [web _doAfterNextPresentationUpdate:^{
        WKWebView *presented = weakWeb;
        if (presented) origami_page_presented((__bridge void *)presented, (__bridge void *)navigation);
    }];
}

void origami_policy(void *block, long policy) { ((__bridge void (^)(WKNavigationActionPolicy))block)(policy); }
void origami_find(void *web, void *query, bool backwards, void *context, void (*done)(void *, bool)) {
    WKFindConfiguration *configuration = [WKFindConfiguration new];
    configuration.backwards = backwards;
    configuration.caseSensitive = NO;
    configuration.wraps = YES;
    [(__bridge WKWebView *)web findString:(__bridge NSString *)query withConfiguration:configuration completionHandler:^(WKFindResult *result) {
        done(context, result.matchFound);
    }];
}
void *origami_block_copy(void *block) { return (__bridge_retained void *)[(__bridge id)block copy]; }
void origami_block_release(void *block) { if (block) { id value = (__bridge_transfer id)block; (void)value; } }
void origami_alert_done(void *block) { ((__bridge void (^)(void))block)(); }
void origami_confirm_done(void *block, bool yes) { ((__bridge void (^)(BOOL))block)(yes); }
void origami_prompt_done(void *block, void *text) { ((__bridge void (^)(NSString *))block)((__bridge NSString *)text); }
void origami_open_panel_done(void *block, void *urls) { ((__bridge void (^)(NSArray<NSURL *> *))block)((__bridge NSArray *)urls); }

// Own an asynchronous AppKit sheet and its WebKit block independently of the
// tab/window lifetime. Cancellation invalidates the callback before late sheet
// completion can run. Panel configuration and browser lifecycle live in Zig.
@interface OrigamiOpenPanelSession : NSObject
@property(strong) NSOpenPanel *panel;
@property(copy) void (^completion)(NSArray<NSURL *> *);
@property void *context;
@property void (*done)(void *, void *);
- (void)finish:(NSArray<NSURL *> *)urls;
@end
@implementation OrigamiOpenPanelSession
- (void)finish:(NSArray<NSURL *> *)urls {
    __attribute__((objc_precise_lifetime)) OrigamiOpenPanelSession *keep = self;
    if (!self.completion) return;
    void (^completion)(NSArray<NSURL *> *) = self.completion;
    void (*done)(void *, void *) = self.done;
    void *context = self.context;
    self.completion = nil;
    self.done = NULL;
    self.context = NULL;
    // Clear the browser's session before WebKit can request another panel.
    done(context, (__bridge void *)keep);
    completion(urls);
}
@end
void *origami_open_panel_create(void *panel, void *block, void *context, void (*done)(void *, void *)) {
    OrigamiOpenPanelSession *session = [OrigamiOpenPanelSession new];
    session.panel = (__bridge NSOpenPanel *)panel;
    session.completion = (__bridge id)block;
    session.context = context;
    session.done = done;
    return (__bridge_retained void *)session;
}
void origami_open_panel_begin(void *value, void *window) {
    OrigamiOpenPanelSession *session = (__bridge OrigamiOpenPanelSession *)value;
    [session.panel beginSheetModalForWindow:(__bridge NSWindow *)window completionHandler:^(NSModalResponse response) {
        [session finish:response == NSModalResponseOK ? session.panel.URLs : nil];
    }];
}
void origami_open_panel_cancel(void *value) {
    __attribute__((objc_precise_lifetime)) OrigamiOpenPanelSession *session = (__bridge OrigamiOpenPanelSession *)value;
    NSOpenPanel *panel = session.panel;
    [session finish:nil];
    if (panel.sheetParent) [panel.sheetParent endSheet:panel returnCode:NSModalResponseCancel];
    [panel orderOut:nil];
}
void origami_context_menu_done(void *block, void *menu) { ((__bridge void (^)(NSMenu *))block)((__bridge NSMenu *)menu); }
void origami_destination(void *block, void *url) { ((__bridge void (^)(NSURL *))block)((__bridge NSURL *)url); }
void origami_permission(void *block, long decision) { ((__bridge void (^)(WKPermissionDecision))block)(decision); }
void origami_download_cancel(void *download, void *context, void (*done)(void *, void *)) {
    [(__bridge WKDownload *)download cancel:^(NSData *data) { done(context, (__bridge void *)data); }];
}
void origami_download_start(void *web, void *request, void *resume, void *context, void (*done)(void *, void *)) {
    void (^completion)(WKDownload *) = ^(WKDownload *download) { done(context, (__bridge void *)download); };
    if (resume) [(__bridge WKWebView *)web resumeDownloadFromResumeData:(__bridge NSData *)resume completionHandler:completion];
    else [(__bridge WKWebView *)web startDownloadUsingRequest:(__bridge NSURLRequest *)request completionHandler:completion];
}
@interface WKWebView (OrigamiGPUProcessSPI)
- (void)_gpuToWebProcessConnectionCountForTesting:(void (^)(NSUInteger))completionHandler;
@end
// Reports -1 when this WebKit cannot count GPU process connections.
void origami_gpu_connection_count(void *web, void *context, void (*done)(void *, long)) {
    WKWebView *view = (__bridge WKWebView *)web;
    if (![view respondsToSelector:@selector(_gpuToWebProcessConnectionCountForTesting:)]) {
        done(context, -1);
        return;
    }
    [view _gpuToWebProcessConnectionCountForTesting:^(NSUInteger count) { done(context, (long)count); }];
}
void origami_after(double seconds, void *context, void (*fire)(void *)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ fire(context); });
}
void origami_fetch(void *url, void *context, void (*done)(void *, void *, void *)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:(__bridge NSURL *)url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!error && [(NSHTTPURLResponse *)response statusCode] != 200)
                done(context, NULL, (__bridge void *)@"HTTP request failed");
            else done(context, (__bridge void *)data, (__bridge void *)error.localizedDescription);
        });
    }] resume];
}
void origami_compile_rules(void *identifier, void *source, void *context, void (*done)(void *, void *, void *)) {
    [[WKContentRuleListStore defaultStore] compileContentRuleListForIdentifier:(__bridge NSString *)identifier encodedContentRuleList:(__bridge NSString *)source completionHandler:^(WKContentRuleList *list, NSError *error) {
        done(context, (__bridge void *)list, (__bridge void *)error.localizedDescription);
    }];
}
void origami_lookup_rules(void *identifier, void *context, void (*done)(void *, void *, void *)) {
    [[WKContentRuleListStore defaultStore] lookUpContentRuleListForIdentifier:(__bridge NSString *)identifier completionHandler:^(WKContentRuleList *list, NSError *error) {
        done(context, (__bridge void *)list, (__bridge void *)error.localizedDescription);
    }];
}
void origami_remove_rules(void *identifier) {
    [[WKContentRuleListStore defaultStore] removeContentRuleListForIdentifier:(__bridge NSString *)identifier completionHandler:^(NSError *error) {}];
}
void origami_evaluate(void *web, void *script, void *context, void (*done)(void *, void *, void *)) {
    [(__bridge WKWebView *)web evaluateJavaScript:(__bridge NSString *)script completionHandler:^(id result, NSError *error) {
        done(context, (__bridge void *)result, (__bridge void *)error);
    }];
}
void origami_icon_links(WKWebView *web, NSString *script, void *context, void (*done)(void *, void *)) {
    [web callAsyncJavaScript:script arguments:@{} inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
           completionHandler:^(id result, NSError *error) { done(context, (__bridge void *)result); }];
}
