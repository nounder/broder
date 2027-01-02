#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>

// Counts real renderer activity without retaining the WebView. The controller
// owns the probe; the test retains it separately to inspect activity after close.
@interface OrigamiPlaybackProbe : NSObject <WKScriptMessageHandler>
@property NSUInteger ticks;
@end
@implementation OrigamiPlaybackProbe
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    self.ticks++;
}
@end
void *origami_test_playback_probe(void *value) {
    OrigamiPlaybackProbe *probe = [OrigamiPlaybackProbe new];
    WKWebView *web = (__bridge WKWebView *)value;
    [web.configuration.userContentController addScriptMessageHandler:probe name:@"playbackProbe"];
    return (__bridge_retained void *)probe;
}
NSUInteger origami_test_playback_ticks(void *value) {
    return [(__bridge OrigamiPlaybackProbe *)value ticks];
}

// Sample actual mask pixels, independently of the configured path/gradient stops.
double origami_test_layer_point_alpha(void *value, double x, double y) {
    CALayer *layer = (__bridge CALayer *)value;
    unsigned char pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return -1;
    CGContextTranslateCTM(context, -floor(x), -floor(y));
    [layer renderInContext:context];
    CGContextRelease(context);
    return pixel[3] / 255.0;
}

// Render the production glyph at sampled pop scales. Detect the solid fixture's
// pixels rather than trusting the layer's frame: an off-center image/mask fails.
// Sampling offscreen model layers keeps the test independent of display timing.
bool origami_test_favicon_pixels(void *viewValue, void *iconValue, double scale) {
    NSView *view = (__bridge NSView *)viewValue;
    CALayer *icon = (__bridge CALayer *)iconValue;
    const size_t resolution = 4, side = 24 * resolution;
    unsigned char pixels[side * side * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, side, side, 8, side * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return false;
    [view displayIfNeeded];
    CATransform3D saved = icon.transform;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    icon.transform = CATransform3DMakeScale(scale, scale, 1);
    CGContextScaleCTM(context, resolution, resolution);
    [view.layer renderInContext:context];
    icon.transform = saved;
    [CATransaction commit];
    CGContextRelease(context);

    const unsigned char *reference = &pixels[(side / 2 * side + side / 2) * 4];
    if (reference[3] < 250 || reference[2] < reference[0] + 40) {
        fprintf(stderr, "Missing blue favicon fixture at scale %.3f (center RGBA %u %u %u %u)\n",
            scale, reference[0], reference[1], reference[2], reference[3]);
        return false;
    }
    size_t minX = side, minY = side, maxX = 0, maxY = 0;
    for (size_t y = 0; y < side; y++) {
        for (size_t x = 0; x < side; x++) {
            const unsigned char *pixel = &pixels[(y * side + x) * 4];
            if (pixel[3] < 250 || abs(pixel[0] - reference[0]) > 5
                || abs(pixel[1] - reference[1]) > 5 || abs(pixel[2] - reference[2]) > 5) continue;
            minX = MIN(minX, x); minY = MIN(minY, y);
            maxX = MAX(maxX, x); maxY = MAX(maxY, y);
        }
    }
    double centerX = (minX + maxX + 1) / (2.0 * resolution);
    double centerY = (minY + maxY + 1) / (2.0 * resolution);
    double width = (maxX - minX + 1) / (double)resolution;
    double height = (maxY - minY + 1) / (double)resolution;
    BOOL centered = fabs(centerX - 12) <= 0.125 && fabs(centerY - 12) <= 0.125;
    BOOL fullSize = fabs(width - 16 * scale) <= 0.5 && fabs(height - 16 * scale) <= 0.5;
    // Loading corners are transparent, with a real gap before the spinner.
    BOOL gap = YES;
    if (scale == 0.75 && CGPathGetBoundingBox([(CAShapeLayer *)icon.mask path]).size.width < 20) {
        size_t sample = (size_t)floor((12 + 7.75 / sqrt(2)) * resolution);
        gap = pixels[(sample * side + sample) * 4 + 3] < 8;
    }
    if (!centered || !fullSize || !gap) {
        fprintf(stderr, "Favicon scale %.3f: center %.3f,%.3f size %.3fx%.3f gap %d\n",
            scale, centerX, centerY, width, height, gap);
    }
    return centered && fullSize && gap;
}

static BOOL hiddenTests;
static BOOL presentationGuardInstalled;
static NSUInteger unexpectedWindowOrders;
static BOOL inspectorGuardInstalled;
static NSUInteger inspectorPresentationAttempts;
static BOOL windowFrontOverrideInstalled;
static __weak NSWindow *presentedWindow;
static NSUInteger windowPresentationAttempts;
static void (*originalWindowFront)(id, SEL, id);
static void (*originalOrderWindow)(id, SEL, NSWindowOrderingMode, NSInteger);
static void (*originalInspectorOrderWindow)(id, SEL, NSWindowOrderingMode, NSInteger);
static void hiddenInspectorFront(id window, SEL command, id sender) {
    inspectorPresentationAttempts += 1;
}
static void hiddenInspectorOrder(id window, SEL command, NSWindowOrderingMode order, NSInteger relativeTo) {
    if (order != NSWindowOut) {
        inspectorPresentationAttempts += 1;
        return;
    }
    originalInspectorOrderWindow(window, command, order, relativeTo);
}
static void hiddenOrderWindow(id window, SEL command, NSWindowOrderingMode order, NSInteger relativeTo) {
    if (order != NSWindowOut) {
        // Fail verification without ever exposing a stray test window to the user.
        unexpectedWindowOrders += 1;
        return;
    }
    originalOrderWindow(window, command, order, relativeTo);
}
static void testWindowFront(NSWindow *window, SEL command, id sender) {
    presentedWindow = window;
    windowPresentationAttempts += 1;
    if (!hiddenTests) originalWindowFront(window, command, sender);
}
void *origami_test_presented_window(void) { return (__bridge void *)presentedWindow; }
NSUInteger origami_test_window_presentation_count(void) { return windowPresentationAttempts; }
void origami_test_prepare(void *windowClass, bool hidden) {
    hiddenTests = hidden;
    presentedWindow = nil;
    windowPresentationAttempts = 0;
    Class cls = (__bridge Class)windowClass;
    if (!windowFrontOverrideInstalled) {
        // Record production presentation calls, stopping only at the desktop
        // boundary in hidden mode; visible tests still reach AppKit normally.
        Method front = class_getInstanceMethod(cls, @selector(makeKeyAndOrderFront:));
        originalWindowFront = (void *)method_getImplementation(front);
        windowFrontOverrideInstalled = class_addMethod(cls, @selector(makeKeyAndOrderFront:),
            (IMP)testWindowFront, method_getTypeEncoding(front));
    }
    if (!hidden) return;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    if (presentationGuardInstalled) return;
    SEL selector = @selector(orderWindow:relativeTo:);
    Method method = class_getInstanceMethod(cls, selector);
    originalOrderWindow = (void *)method_getImplementation(method);
    presentationGuardInstalled = class_addMethod(cls, selector, (IMP)hiddenOrderWindow, method_getTypeEncoding(method));
    presentationGuardInstalled &= windowFrontOverrideInstalled;
    // The real inspector frontend still loads and connects; only presenting
    // its separate native window is suppressed in the test process.
    Class inspector = NSClassFromString(@"_WKInspectorWindow");
    if (!inspector) return;
    Method order = class_getInstanceMethod(inspector, selector);
    originalInspectorOrderWindow = (void *)method_getImplementation(order);
    BOOL orderGuard = class_addMethod(inspector, selector, (IMP)hiddenInspectorOrder, method_getTypeEncoding(order));
    SEL frontSelector = @selector(makeKeyAndOrderFront:);
    Method front = class_getInstanceMethod(inspector, frontSelector);
    BOOL frontGuard = class_addMethod(inspector, frontSelector, (IMP)hiddenInspectorFront, method_getTypeEncoding(front));
    inspectorGuardInstalled = orderGuard && frontGuard;
}

bool origami_test_inspector_guard_ready(void) { return !hiddenTests || inspectorGuardInstalled; }
bool origami_test_inspector_presentation_attempted(void) { return !hiddenTests || inspectorPresentationAttempts > 0; }

// Retain empty WKProcessPool shells across tests in the shard process: closed
// WKWebViews still terminate their WebContent processes via _close, while
// avoiding a macOS 27 WebKit race between ~WebProcessPool on the main thread
// and IPC::StreamConnectionWorkQueue::processStreams on GPU stream teardown.
static NSMutableSet<WKProcessPool *> *retainedProcessPools;
static id (*originalWebViewInit)(id, SEL, NSRect, WKWebViewConfiguration *);
static id testWebViewInit(WKWebView *self, SEL command, NSRect frame, WKWebViewConfiguration *configuration) {
    if (configuration.processPool) {
        if (!retainedProcessPools) retainedProcessPools = [NSMutableSet new];
        [retainedProcessPools addObject:configuration.processPool];
    }
    return originalWebViewInit(self, command, frame, configuration);
}
__attribute__((constructor)) static void installTestProcessPoolRetention(void) {
    Method init = class_getInstanceMethod(WKWebView.class, @selector(initWithFrame:configuration:));
    if (init) originalWebViewInit = (void *)method_setImplementation(init, (IMP)testWebViewInit);
}

@interface WKWebView (OrigamiTestPresentation)
- (void)_doAfterNextPresentationUpdate:(void (^)(void))completion;
@end

// Waits for two presentation updates, so the web process has seen what came before.
void origami_web_wait_presentation(void *value, bool *done) {
    WKWebView *web = (__bridge WKWebView *)value;
    if (!web) { *done = true; return; }
    [web _doAfterNextPresentationUpdate:^{
        [web _doAfterNextPresentationUpdate:^{
            *done = true;
        }];
    }];
}

bool origami_test_desktop_isolated(void) {
    if (!hiddenTests) return true;
    if (!presentationGuardInstalled || unexpectedWindowOrders || NSApp.active || NSApp.activationPolicy != NSApplicationActivationPolicyProhibited) return false;
    for (NSWindow *window in NSApp.windows) {
        if (window.visible || window.keyWindow || window.mainWindow) return false;
    }
    return true;
}

// Keep the production NSOpenPanel and sheet completion ABI. Replace only its
// presentation and user selection so tests never open a system dialog.
static NSOpenPanel *uploadPanel;
static NSWindow *uploadParent;
static NSArray<NSURL *> *uploadURLs;
static void (^uploadCompletion)(NSModalResponse);
static IMP originalUploadBegin, originalUploadURLs;
static void hiddenUploadBegin(NSOpenPanel *panel, SEL selector, NSWindow *window, void (^completion)(NSModalResponse)) {
    NSCAssert(!uploadCompletion, @"Finish the previous test picker first");
    uploadPanel = panel;
    uploadParent = window;
    uploadCompletion = [completion copy];
}
static NSArray<NSURL *> *selectedUploadURLs(NSOpenPanel *panel, SEL selector) {
    if (panel == uploadPanel) return uploadURLs;
    return ((NSArray *(*)(id, SEL))originalUploadURLs)(panel, selector);
}
void origami_test_open_panel_install(bool enabled) {
    Class cls = NSOpenPanel.class;
    SEL begin = @selector(beginSheetModalForWindow:completionHandler:);
    SEL urls = @selector(URLs);
    if (enabled) {
        Method beginMethod = class_getInstanceMethod(cls, begin);
        Method urlsMethod = class_getInstanceMethod(cls, urls);
        originalUploadBegin = method_getImplementation(beginMethod);
        originalUploadURLs = method_getImplementation(urlsMethod);
        class_replaceMethod(cls, begin, (IMP)hiddenUploadBegin, method_getTypeEncoding(beginMethod));
        class_replaceMethod(cls, urls, (IMP)selectedUploadURLs, method_getTypeEncoding(urlsMethod));
    } else {
        NSCAssert(!uploadCompletion, @"Unfinished test picker");
        class_replaceMethod(cls, begin, originalUploadBegin, "v@:@@?");
        class_replaceMethod(cls, urls, originalUploadURLs, "@@:");
    }
}
void *origami_test_open_panel(void) { return (__bridge void *)uploadPanel; }
void *origami_test_open_panel_parent(void) { return (__bridge void *)uploadParent; }
void origami_test_open_panel_complete(void *urls, bool accepted) {
    NSCAssert(uploadCompletion, @"No pending test picker");
    uploadURLs = (__bridge NSArray *)urls;
    void (^completion)(NSModalResponse) = uploadCompletion;
    uploadCompletion = nil;
    completion(accepted ? NSModalResponseOK : NSModalResponseCancel);
    uploadURLs = nil;
    uploadPanel = nil;
    uploadParent = nil;
}

// Exercise the registered WebKit delegate selector and its actual block ABI
// without asking NSMenu to enter a desktop popup/tracking loop.
@interface OrigamiTestHitResult : NSObject
@property(nonatomic, strong) NSURL *absoluteLinkURL;
@property(nonatomic, strong) NSURL *absoluteImageURL;
@property(nonatomic, strong) NSURL *absoluteMediaURL;
@property(nonatomic) NSInteger elementType;
@property(nonatomic) BOOL isContentEditable;
@end
@implementation OrigamiTestHitResult @end
@interface OrigamiTestContextElement : NSObject
@property(nonatomic, strong) OrigamiTestHitResult *hitTestResult;
@end
@implementation OrigamiTestContextElement @end
@protocol OrigamiTestContextDelegate
- (void)_webView:(WKWebView *)web getContextMenuFromProposedMenu:(NSMenu *)proposed
    forElement:(id)element userInfo:(id)info completionHandler:(void (^)(NSMenu *))completion;
@end
void *origami_test_context_media_menu(void *webValue, void *proposed, void *url,
    void *image, void *media, NSInteger elementType, bool editable) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    OrigamiTestContextElement *element = [OrigamiTestContextElement new];
    element.hitTestResult = [OrigamiTestHitResult new];
    element.hitTestResult.absoluteLinkURL = (__bridge NSURL *)url;
    element.hitTestResult.absoluteImageURL = (__bridge NSURL *)image;
    element.hitTestResult.absoluteMediaURL = (__bridge NSURL *)media;
    element.hitTestResult.elementType = elementType;
    element.hitTestResult.isContentEditable = editable;
    __block NSMenu *result;
    __block NSUInteger calls = 0;
    [(id<OrigamiTestContextDelegate>)web.UIDelegate _webView:web
        getContextMenuFromProposedMenu:(__bridge NSMenu *)proposed forElement:element userInfo:nil
        completionHandler:^(NSMenu *menu) { result = menu; calls += 1; }];
    return calls == 1 ? (__bridge_retained void *)result : NULL;
}
void *origami_test_context_menu(void *webValue, void *proposed, void *url, bool editable) {
    return origami_test_context_media_menu(webValue, proposed, url, NULL, NULL, 0, editable);
}

// Exercise the native tracking mode without displaying a menu or posting input.
bool origami_test_menu_action_while_tracking(void *menuValue, NSUInteger index) {
    NSMenu *menu = (__bridge NSMenu *)menuValue;
    __block BOOL dispatched = NO;
    [NSRunLoop.currentRunLoop performInModes:@[NSEventTrackingRunLoopMode] block:^{
        [menu performActionForItemAtIndex:index];
        dispatched = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!dispatched && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSEventTrackingRunLoopMode beforeDate:deadline];
    return dispatched;
}

@protocol OrigamiTestContextDownloadDelegate <WKNavigationDelegate>
- (void)_webView:(WKWebView *)web contextMenuDidCreateDownload:(WKDownload *)download;
@end
bool origami_test_context_download(void *webValue, void *urlValue) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    if (![web.navigationDelegate respondsToSelector:@selector(_webView:contextMenuDidCreateDownload:)]) return false;
    NSURLRequest *request = [NSURLRequest requestWithURL:(__bridge NSURL *)urlValue];
    [web startDownloadUsingRequest:request completionHandler:^(WKDownload *download) {
        id<OrigamiTestContextDownloadDelegate> delegate = (id)web.navigationDelegate;
        if ([delegate respondsToSelector:@selector(_webView:contextMenuDidCreateDownload:)])
            [delegate _webView:web contextMenuDidCreateDownload:download];
        else [download cancel:^(NSData *data) {}];
    }];
    return true;
}

// Copy actions run through AppKit against a private pasteboard, leaving the
// user's clipboard untouched while verifying actual URL text and menu dispatch.
static NSPasteboard *copyPasteboard;
static IMP originalGeneralPasteboard;
static NSPasteboard *testGeneralPasteboard(id cls, SEL selector) { return copyPasteboard; }
void origami_test_clipboard_install(bool enabled) {
    Method method = class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard));
    if (enabled) {
        copyPasteboard = [NSPasteboard pasteboardWithUniqueName];
        originalGeneralPasteboard = method_setImplementation(method, (IMP)testGeneralPasteboard);
    } else {
        method_setImplementation(method, originalGeneralPasteboard);
        [copyPasteboard releaseGlobally];
        copyPasteboard = nil;
    }
}

@interface OrigamiTestNavigationAction : NSObject
@property(nonatomic, strong) NSURLRequest *request;
@property(nonatomic) NSEventModifierFlags modifierFlags;
@property(nonatomic) WKNavigationType navigationType;
@property(nonatomic) NSInteger buttonNumber;
@property(nonatomic, strong) id targetFrame;
@property(nonatomic, strong) id sourceFrame;
@property(nonatomic) BOOL shouldPerformDownload;
@end
@implementation OrigamiTestNavigationAction @end
@interface OrigamiTestFrame : NSObject
@property(nonatomic) BOOL isMainFrame;
@end
@implementation OrigamiTestFrame @end

// Capture app handoffs without launching apps or touching the user's URL
// registrations. Only the fixture scheme and mailto: have installed handlers.
// Apps can be "removed" and launches can fail to exercise recovery paths.
static IMP originalWorkspaceOpen;
static IMP originalWorkspaceApplicationURL;
static IMP originalWorkspaceApplicationURLs;
static IMP originalWorkspaceSetDefault;
static NSMutableArray<NSURL *> *externalURLs;
static NSMutableArray<NSURL *> *externalApps;
static NSMutableArray<NSString *> *externalDefaults;
static NSUInteger externalLookups;
static NSInteger externalInstalled;
static BOOL externalOpenFails;
// Installed: 0 both apps, 1 TextEdit only, 2 none, 3 Preview only.
static NSArray<NSURL *> *testFixtureApps(NSURL *url) {
    NSURL *textEdit = [NSURL fileURLWithPath:@"/System/Applications/TextEdit.app"];
    NSURL *preview = [NSURL fileURLWithPath:@"/System/Applications/Preview.app"];
    if ([url.scheme isEqual:@"mailto"]) return @[textEdit];
    if (![url.scheme isEqual:@"origami-oauth-test"]) return @[];
    if (externalInstalled == 1) return @[textEdit];
    if (externalInstalled == 2) return @[];
    if (externalInstalled == 3) return @[preview];
    return @[textEdit, preview];
}
static void testWorkspaceOpen(id workspace, SEL selector, NSArray<NSURL *> *urls, NSURL *application, id configuration, void (^handler)(NSRunningApplication *, NSError *)) {
    if (externalOpenFails) {
        handler(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:@{NSLocalizedDescriptionKey: @"The application can’t be found."}]);
        return;
    }
    [externalURLs addObjectsFromArray:urls];
    [externalApps addObject:application];
    handler(nil, nil);
}
static NSURL *testWorkspaceApplicationURL(id workspace, SEL selector, NSURL *url) {
    externalLookups++;
    return testFixtureApps(url).firstObject;
}
static NSArray<NSURL *> *testWorkspaceApplicationURLs(id workspace, SEL selector, NSURL *url) {
    return testFixtureApps(url);
}
static void testWorkspaceSetDefault(id workspace, SEL selector, NSURL *application, NSString *scheme, void (^handler)(NSError *)) {
    [externalDefaults addObject:[NSString stringWithFormat:@"%@ %@", scheme, application.lastPathComponent]];
    if (handler) handler(nil);
}
void origami_test_external_urls_install(BOOL enabled) {
    Method open = class_getInstanceMethod(NSWorkspace.class, @selector(openURLs:withApplicationAtURL:configuration:completionHandler:));
    Method application = class_getInstanceMethod(NSWorkspace.class, @selector(URLForApplicationToOpenURL:));
    Method applications = class_getInstanceMethod(NSWorkspace.class, @selector(URLsForApplicationsToOpenURL:));
    Method setDefault = class_getInstanceMethod(NSWorkspace.class, @selector(setDefaultApplicationAtURL:toOpenURLsWithScheme:completionHandler:));
    if (enabled) {
        externalURLs = [NSMutableArray new];
        externalApps = [NSMutableArray new];
        externalDefaults = [NSMutableArray new];
        externalLookups = 0;
        externalInstalled = 0;
        externalOpenFails = NO;
        originalWorkspaceOpen = method_setImplementation(open, (IMP)testWorkspaceOpen);
        originalWorkspaceApplicationURL = method_setImplementation(application, (IMP)testWorkspaceApplicationURL);
        originalWorkspaceApplicationURLs = method_setImplementation(applications, (IMP)testWorkspaceApplicationURLs);
        originalWorkspaceSetDefault = method_setImplementation(setDefault, (IMP)testWorkspaceSetDefault);
    } else {
        method_setImplementation(open, originalWorkspaceOpen);
        method_setImplementation(application, originalWorkspaceApplicationURL);
        method_setImplementation(applications, originalWorkspaceApplicationURLs);
        method_setImplementation(setDefault, originalWorkspaceSetDefault);
        externalURLs = nil;
        externalApps = nil;
        externalDefaults = nil;
    }
}
NSUInteger origami_test_external_url_count(void) { return externalURLs.count; }
void *origami_test_external_url(void) { return (__bridge void *)externalURLs.lastObject; }
void *origami_test_external_app(void) { return (__bridge void *)externalApps.lastObject.lastPathComponent; }
void *origami_test_external_default(void) { return (__bridge void *)externalDefaults.lastObject; }
NSUInteger origami_test_external_lookup_count(void) { return externalLookups; }
void origami_test_external_installed(NSInteger installed) { externalInstalled = installed; }
void origami_test_external_open_fails(BOOL fails) { externalOpenFails = fails; }

NSInteger origami_test_navigation_policy(void *webValue, void *url, BOOL mainFrame, BOOL download) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    OrigamiTestNavigationAction *action = [OrigamiTestNavigationAction new];
    action.request = [NSURLRequest requestWithURL:(__bridge NSURL *)url];
    action.navigationType = WKNavigationTypeOther;
    action.shouldPerformDownload = download;
    OrigamiTestFrame *frame = [OrigamiTestFrame new]; frame.isMainFrame = mainFrame; action.targetFrame = frame;
    __block NSInteger result = -1;
    __block NSUInteger calls = 0;
    [web.navigationDelegate webView:web decidePolicyForNavigationAction:(id)action decisionHandler:^(WKNavigationActionPolicy policy) { result = policy; calls++; }];
    return calls == 1 ? result : -1;
}
// Starts the sign-in an extension asks for through identity.launchWebAuthFlow,
// without installing one: the flow only needs the extension's identifier.
@interface NSObject (OrigamiTestSignIn)
- (void)launchAuthFlow:(NSDictionary *)parameters entry:(id)entry reply:(void (^)(id, NSError *))reply;
@end
static NSString *OrigamiTestSignInResult;
bool origami_test_extension_sign_in(void *manager, void *url) {
    OrigamiTestSignInResult = nil;
    id entry = [NSClassFromString(@"BREEntry") new];
    [entry setValue:@"abcdefghijklmnopabcdefghijklmnop" forKey:@"identifier"];
    [(__bridge id)manager launchAuthFlow:@{@"url": ((__bridge NSURL *)url).absoluteString, @"interactive": @YES} entry:entry reply:^(id reply, NSError *error) {
        OrigamiTestSignInResult = error ? [@"error: " stringByAppendingString:error.localizedDescription] : reply[@"url"];
    }];
    return [[(__bridge id)manager valueForKey:@"authFlows"] count] == 1;
}
void *origami_test_extension_sign_in_result(void) { return (__bridge void *)OrigamiTestSignInResult; }
// Leaves in the runtime what an extension's capture of a tab leaves there,
// without an extension: a tab recorded with or without its sound. Nothing
// listens to that sound, which the native tests do not ask for.
@interface NSObject (OrigamiTestCapture)
- (void)tendCaptureSound;
- (void)publish;
@end
void origami_test_extension_capture(void *pointer, void *tab, bool audio) {
    id manager = (__bridge id)pointer;
    NSString *identifier = @"abcdefghijklmnopabcdefghijklmnop";
    [manager setValue:nil forKey:@"captureSoundClass"];
    id entry = [NSClassFromString(@"BREEntry") new];
    [entry setValue:identifier forKey:@"identifier"];
    [entry setValue:[@{@"name": @"Recorder: test notes"} mutableCopy] forKey:@"metadata"];
    [[manager valueForKey:@"entries"] setObject:entry forKey:identifier];
    id capture = [NSClassFromString(@"BRECapture") new];
    [capture setValue:identifier forKey:@"extension"];
    [capture setValue:(__bridge NSString *)tab forKey:@"tab"];
    [capture setValue:@(audio) forKey:@"audio"];
    [[manager valueForKey:@"captures"] addObject:capture];
    [manager publish];
    [manager tendCaptureSound];
}
NSInteger origami_test_frame_policy(void *webValue, void *url, BOOL mainFrame) {
    return origami_test_navigation_policy(webValue, url, mainFrame, NO);
}
// WebKit numbers the buttons of a navigation action 1 (left), 2 (right) and 4 (middle).
static bool linkPolicy(void *webValue, void *url, NSUInteger modifiers, NSInteger button) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    OrigamiTestNavigationAction *action = [OrigamiTestNavigationAction new];
    action.request = [NSURLRequest requestWithURL:(__bridge NSURL *)url];
    action.modifierFlags = modifiers;
    action.navigationType = WKNavigationTypeLinkActivated;
    action.buttonNumber = button;
    __block NSUInteger calls = 0;
    __block WKNavigationActionPolicy result = WKNavigationActionPolicyAllow;
    [web.navigationDelegate webView:web decidePolicyForNavigationAction:(id)action
        decisionHandler:^(WKNavigationActionPolicy policy) { result = policy; calls += 1; }];
    return calls == 1 && result == WKNavigationActionPolicyCancel;
}
bool origami_test_link_policy(void *webValue, void *url, NSUInteger modifiers) { return linkPolicy(webValue, url, modifiers, 1); }
bool origami_test_middle_link_policy(void *webValue, void *url, NSUInteger modifiers) { return linkPolicy(webValue, url, modifiers, 4); }
// A real middle click in the page, at a point local to the web view. Hidden
// windows have no WindowServer dispatch, so the web view gets the pair itself.
void origami_test_middle_click(void *webValue, double x, double y) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    NSPoint point = [web convertPoint:NSMakePoint(x, y) toView:nil];
    NSEvent *events[2];
    for (int i = 0; i < 2; i++) {
        // As for wheels, compensate for eventWithCGEvent:'s flipped screen conversion.
        CGEventRef cg = CGEventCreateMouseEvent(NULL, i ? kCGEventOtherMouseUp : kCGEventOtherMouseDown,
            CGPointMake(point.x, NSMaxY(NSScreen.screens.firstObject.frame) - point.y), kCGMouseButtonCenter);
        CGEventSetIntegerValueField(cg, kCGMouseEventClickState, 1);
        events[i] = [NSEvent eventWithCGEvent:cg];
        CFRelease(cg);
    }
    [web otherMouseDown:events[0]];
    [web otherMouseUp:events[1]];
}

// Coordinates are local to reference, never screen coordinates. Verify the real
// hit-test target before delivering a down/up pair to the native responder.
// Queue mouse-up first because NSButton's mouseDown runs a nested tracking loop.
bool origami_test_click(void *referenceValue, double x, double y, void *expectedValue, NSUInteger modifiers) {
    NSView *reference = (__bridge NSView *)referenceValue;
    __attribute__((objc_precise_lifetime)) NSView *expected = (__bridge NSView *)expectedValue;
    NSWindow *window = reference.window;
    if (!window || expected.window != window) return false;
    [window.contentView layoutSubtreeIfNeeded];
    NSPoint point = [reference convertPoint:NSMakePoint(x, y) toView:nil];
    NSPoint rootPoint = [window.contentView.superview convertPoint:point fromView:nil];
    __attribute__((objc_precise_lifetime)) NSView *hit = [window.contentView hitTest:rootPoint];
    // A control can contain labels/images that forward mouseDown to it. Keep
    // that real responder path; an unrelated overlapping view is a failure.
    if (!hit || (hit != expected && ![hit isDescendantOf:expected])) return false;
    NSTimeInterval timestamp = NSProcessInfo.processInfo.systemUptime;
    NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point
        modifierFlags:modifiers timestamp:timestamp windowNumber:window.windowNumber context:nil
        eventNumber:1 clickCount:1 pressure:1];
    NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:point
        modifierFlags:modifiers timestamp:timestamp + 0.001 windowNumber:window.windowNumber context:nil
        eventNumber:2 clickCount:1 pressure:0];
    // Establish currentEvent before native mouse tracking, just as for keys.
    [NSApp postEvent:down atStart:YES];
    down = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown untilDate:NSDate.distantPast
        inMode:NSEventTrackingRunLoopMode dequeue:YES];
    if (!down) return false;
    [NSApp postEvent:up atStart:YES];
    // Unordered windows have no WindowServer gesture dispatch. Newer AppKit
    // routes standard NSControl clicks through a gesture recognizer, so its
    // mouseDown: no longer starts cell tracking. Use the public native cell
    // tracking entry point for those buttons; preserve custom mouse handlers
    // (including tab dragging) and other responders.
    NSView *button = hit;
    while (button && ![button isKindOfClass:NSButton.class]) button = button.superview;
    if (button && class_getMethodImplementation(button.class, @selector(mouseDown:)) ==
        class_getMethodImplementation(NSControl.class, @selector(mouseDown:))) {
        NSButton *control = (NSButton *)button;
        if (control.enabled) [control.cell trackMouse:down inRect:control.bounds ofView:control untilMouseUp:YES];
    } else {
        [hit mouseDown:down];
    }
    // Controls normally consume this while tracking. Views without a tracking
    // loop receive the queued release here instead; no event leaks into a test.
    NSEvent *remaining = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp untilDate:NSDate.distantPast
        inMode:NSEventTrackingRunLoopMode dequeue:YES];
    // Posting round-trips through AppKit's event queue, which can copy the event
    // and quantize its timestamp. Keep sub-microsecond tolerance for that round-trip.
    if (remaining && (remaining.eventNumber != up.eventNumber ||
        fabs(remaining.timestamp - up.timestamp) > 0.000001 || remaining.windowNumber != up.windowNumber ||
        remaining.modifierFlags != up.modifierFlags ||
        !NSEqualPoints(remaining.locationInWindow, up.locationInWindow))) {
        fprintf(stderr, "Click encountered an unexpected queued mouse-up event: remaining=%s expected=%s\n", remaining.description.UTF8String, up.description.UTF8String);
        [NSApp postEvent:remaining atStart:YES];
        return false;
    }
    if (remaining) [hit mouseUp:remaining];
    return origami_test_desktop_isolated();
}

// Measure layout directly: firstRectForCharacterRange: is an IME API which can
// return NSZeroRect for an insertion point in an unordered test window. Do not
// call scrollRangeToVisible: here; the keyboard handling must do the scrolling.
NSRect origami_test_caret_rect(void *editorValue) {
    NSTextView *editor = (__bridge NSTextView *)editorValue;
    if (!editor || !editor.string.length || editor.selectedRange.length) return NSZeroRect;
    // Reading layoutManager would switch the editor into legacy TextKit.
    NSTextLayoutManager *manager = editor.textLayoutManager;
    NSTextRange *selection = manager.textSelections.firstObject.textRanges.firstObject;
    if (!selection.isEmpty) return NSZeroRect;
    __block NSRect result = NSZeroRect;
    [manager enumerateTextSegmentsInRange:selection type:NSTextLayoutManagerSegmentTypeSelection options:0
        usingBlock:^BOOL(NSTextRange *range, CGRect frame, CGFloat baseline, NSTextContainer *container) {
            result = NSOffsetRect(frame, editor.textContainerOrigin.x, editor.textContainerOrigin.y);
            return NO;
        }];
    return result;
}

// Saves what the web view renders, which a window snapshot cannot see.
bool origami_test_web_png(void *webValue, void *path) {
    __block BOOL done = NO;
    __block BOOL saved = NO;
    [(__bridge WKWebView *)webValue takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
        NSBitmapImageRep *rep = image ? [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] : nil;
        saved = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:(__bridge NSString *)path atomically:YES];
        done = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return saved;
}

// Measure the rendered marker, independently of WebKit's viewport geometry APIs.
double origami_test_web_anchor_distance(void *webValue, double x, double y) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    __block BOOL done = NO;
    __block double distance = INFINITY;
    [web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
        NSBitmapImageRep *rep = image ? [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] : nil;
        NSInteger minX = rep.pixelsWide, minY = rep.pixelsHigh;
        NSCAssert(!rep || (rep.bitsPerSample == 8 && rep.samplesPerPixel >= 3 &&
            rep.colorSpace.colorSpaceModel == NSColorSpaceModelRGB), @"Expected an RGB WebKit snapshot");
        for (NSInteger py = 0; py < rep.pixelsHigh; py++) {
            for (NSInteger px = 0; px < rep.pixelsWide; px++) {
                NSUInteger pixel[5] = {0};
                [rep getPixel:pixel atX:px y:py];
                if (pixel[0] > 204 && pixel[1] < 51 && pixel[2] < 51) {
                    minX = MIN(minX, px);
                    minY = MIN(minY, py);
                }
            }
        }
        if (rep && minX < rep.pixelsWide && minY < rep.pixelsHigh)
            distance = hypot(minX * web.bounds.size.width / rep.pixelsWide - x,
                             minY * web.bounds.size.height / rep.pixelsHigh - y);
        done = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return distance;
}

// Native test events stay inside the test process; no system input is posted.
@interface NSEvent (OrigamiTestGestureBacking)
- (instancetype)_initWithCGEvent:(CGEventRef)event eventRef:(void *)eventRef;
@end
@interface OrigamiTestMagnifyEvent : NSEvent
@property NSPoint testLocation;
@property CGFloat testMagnification;
@property NSEventPhase testPhase;
@property(weak) NSWindow *testWindow;
@end
@implementation OrigamiTestMagnifyEvent
- (NSEventType)type { return NSEventTypeMagnify; }
- (NSPoint)locationInWindow { return self.testLocation; }
- (CGFloat)magnification { return self.testMagnification; }
- (NSEventPhase)phase { return self.testPhase; }
- (NSWindow *)window { return self.testWindow; }
- (NSInteger)windowNumber { return self.testWindow.windowNumber; }
@end
@interface OrigamiTestWheelEvent : NSEvent
@property NSPoint testLocation;
@property(weak) NSWindow *testWindow;
@end
@implementation OrigamiTestWheelEvent
- (NSPoint)locationInWindow { return self.testLocation; }
- (NSWindow *)window { return self.testWindow; }
- (NSInteger)windowNumber { return self.testWindow.windowNumber; }
@end
void origami_test_magnify(void *referenceValue, double x, double y, double delta, NSUInteger phase) {
    NSView *reference = (__bridge NSView *)referenceValue;
    CGEventRef cg = CGEventCreate(NULL);
    CGEventSetType(cg, kCGEventMouseMoved);
    OrigamiTestMagnifyEvent *event = [[OrigamiTestMagnifyEvent alloc] _initWithCGEvent:cg eventRef:NULL];
    CFRelease(cg);
    event.testLocation = [reference convertPoint:NSMakePoint(x, y) toView:nil];
    event.testMagnification = delta;
    event.testPhase = phase;
    event.testWindow = reference.window;
    [reference.window sendEvent:event];
}

// Hidden windows have no WindowServer hit-test dispatch. Replace only the
// NSWindow superclass boundary while sending a local wheel; OrigamiWindow's
// production interception runs first, then untouched input reaches its actual
// hit responder. This never selects or calls a zoom fallback.
static IMP localScrollOriginal;
static void localScrollSend(NSWindow *window, SEL selector, NSEvent *event) {
    if (event.type == NSEventTypeScrollWheel) {
        NSView *root = window.contentView;
        NSView *hit = [root hitTest:[root convertPoint:event.locationInWindow fromView:nil]];
        [hit scrollWheel:event];
        return;
    }
    ((void (*)(id, SEL, id))localScrollOriginal)(window, selector, event);
}
void origami_test_send_scroll(void *windowValue, void *eventValue) {
    NSWindow *window = (__bridge NSWindow *)windowValue;
    NSEvent *event = (__bridge NSEvent *)eventValue;
    if (!hiddenTests) { [window sendEvent:event]; return; }
    Method method = class_getInstanceMethod(NSWindow.class, @selector(sendEvent:));
    localScrollOriginal = method_setImplementation(method, (IMP)localScrollSend);
    @try { [window sendEvent:event]; }
    @finally { method_setImplementation(method, localScrollOriginal); }
}

void *origami_test_scroll_event(void *referenceValue, double x, double y, double delta,
    bool precise, NSUInteger modifiers) {
    NSView *reference = (__bridge NSView *)referenceValue;
    NSPoint local = [reference convertPoint:NSMakePoint(x, y) toView:nil];
    CGEventRef cg = CGEventCreateScrollWheelEvent(NULL,
        precise ? kCGScrollEventUnitPixel : kCGScrollEventUnitLine, 1, (int32_t)delta);
    // These unposted events have no associated onscreen window. As in WebKit's
    // event sender, compensate for eventWithCGEvent:'s flipped screen conversion
    // so locationInWindow contains the local position used by sendEvent:.
    CGEventSetLocation(cg, CGPointMake(local.x, NSMaxY(NSScreen.screens.firstObject.frame) - local.y));
    CGEventSetFlags(cg, (CGEventFlags)modifiers);
    CGEventSetDoubleValueField(cg, kCGScrollWheelEventFixedPtDeltaAxis1, delta);
    if (precise) CGEventSetDoubleValueField(cg, kCGScrollWheelEventPointDeltaAxis1, delta);
    OrigamiTestWheelEvent *event = [[OrigamiTestWheelEvent alloc] _initWithCGEvent:cg eventRef:NULL];
    CFRelease(cg);
    event.testLocation = local;
    event.testWindow = reference.window;
    return (__bridge_retained void *)event;
}

// Unordered NSWindows have no WindowServer window number. Keep the real
// recipient on the event so WebKit's asynchronous NSApp resend can route it.
@interface OrigamiTestKeyEvent : NSEvent
@property(weak) NSWindow *testWindow;
@property(copy) NSString *testCharacters;
@end
@implementation OrigamiTestKeyEvent
- (NSWindow *)window { return self.testWindow; }
- (NSInteger)windowNumber { return self.testWindow.windowNumber; }
- (NSString *)characters { return self.testCharacters; }
- (NSString *)charactersIgnoringModifiers { return self.testCharacters; }
@end

void *origami_test_key_event(void *window, const char *characters, NSUInteger modifiers, unsigned short code) {
    NSString *text = [NSString stringWithUTF8String:characters];
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:modifiers timestamp:0 windowNumber:((__bridge NSWindow *)window).windowNumber
        context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
    OrigamiTestKeyEvent *local = [[OrigamiTestKeyEvent alloc] _initWithCGEvent:event.CGEvent eventRef:NULL];
    local.testWindow = (__bridge NSWindow *)window;
    local.testCharacters = text;
    return (__bridge_retained void *)local;
}

void *origami_test_trackpad_event(void *referenceValue, double x, double y, double delta,
    NSUInteger modifiers, int64_t phase, int64_t momentum) {
    OrigamiTestWheelEvent *source = (__bridge_transfer OrigamiTestWheelEvent *)origami_test_scroll_event(referenceValue, x, y, delta, true, modifiers);
    CGEventRef cg = CGEventCreateCopy(source.CGEvent);
    CGEventSetIntegerValueField(cg, kCGScrollWheelEventScrollPhase, phase);
    CGEventSetIntegerValueField(cg, kCGScrollWheelEventMomentumPhase, momentum);
    OrigamiTestWheelEvent *event = [[OrigamiTestWheelEvent alloc] _initWithCGEvent:cg eventRef:NULL];
    CFRelease(cg);
    event.testLocation = source.testLocation;
    event.testWindow = source.testWindow;
    return (__bridge_retained void *)event;
}

bool origami_test_key(void *windowValue, const char *characters, NSUInteger modifiers, unsigned short code) {
    NSWindow *window = (__bridge NSWindow *)windowValue;
    NSEvent *event = (__bridge_transfer NSEvent *)origami_test_key_event(windowValue, characters, modifiers, code);
    // Dequeuing establishes NSApp.currentEvent, just as the normal event loop
    // does. Native text delegates must see this event's modifiers, not an old click.
    [NSApp postEvent:event atStart:YES];
    event = [NSApp nextEventMatchingMask:NSEventMaskKeyDown untilDate:NSDate.distantPast
        inMode:NSDefaultRunLoopMode dequeue:YES];
    if (!event) return false;
    if (![window performKeyEquivalent:event]) {
        if (!window.firstResponder) return false;
        [window.firstResponder keyDown:event];
    }
    return origami_test_desktop_isolated();
}

@interface WKWebView (OrigamiTestPendingKeys)
- (void)_doAfterProcessingAllPendingKeyEvents:(void (^)(void))completion;
@end
bool origami_test_wait_keys(void *value) {
    WKWebView *web = (__bridge WKWebView *)value;
    __block BOOL done = NO;
    [web _doAfterProcessingAllPendingKeyEvents:^{ done = YES; }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return done;
}

// Observe the superclass fallback without letting AppKit sound its alert.
// The production OrigamiWindow method and WebKit's input path stay intact.
static IMP originalWindowKeyDown;
static NSWindow *keyFallbackWindow;
static NSUInteger keyFallbackCount;
static void testWindowKeyDown(NSWindow *window, SEL selector, NSEvent *event) {
    if (window == keyFallbackWindow) { keyFallbackCount += 1; return; }
    ((void (*)(id, SEL, id))originalWindowKeyDown)(window, selector, event);
}
void origami_test_key_fallback_install(void *value) {
    keyFallbackWindow = (__bridge NSWindow *)value;
    keyFallbackCount = 0;
    Method method = class_getInstanceMethod(NSWindow.class, @selector(keyDown:));
    originalWindowKeyDown = method_getImplementation(method);
    class_replaceMethod(NSWindow.class, @selector(keyDown:), (IMP)testWindowKeyDown, method_getTypeEncoding(method));
}
NSUInteger origami_test_key_fallback_count(void) { return keyFallbackCount; }
void origami_test_key_fallback_remove(void) {
    class_replaceMethod(NSWindow.class, @selector(keyDown:), originalWindowKeyDown, "v@:@");
    keyFallbackWindow = nil;
}
bool origami_test_key_up(void *windowValue, const char *characters, NSUInteger modifiers, unsigned short code) {
    NSWindow *window = (__bridge NSWindow *)windowValue;
    NSEvent *down = (__bridge_transfer NSEvent *)origami_test_key_event(windowValue, characters, modifiers, code);
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyUp location:down.locationInWindow
        modifierFlags:down.modifierFlags timestamp:0 windowNumber:window.windowNumber
        context:nil characters:down.characters charactersIgnoringModifiers:down.charactersIgnoringModifiers
        isARepeat:NO keyCode:code];
    [window.firstResponder keyUp:event];
    return origami_test_desktop_isolated();
}

// Exercise the production ephemeral session without network/DNS dependencies.
#import <stdatomic.h>
static NSData *iconFixture;
static atomic_int iconRequests;
@interface OrigamiIconProtocol : NSURLProtocol @end
@implementation OrigamiIconProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return iconFixture && [request.URL.host isEqualToString:@"origami.test"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    atomic_fetch_add(&iconRequests, 1);
    BOOL missing = [self.request.URL.path isEqualToString:@"/missing.png"];
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:missing ? 404 : 200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"image/png"}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    if (!missing) [self.client URLProtocol:self didLoadData:iconFixture];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end
void origami_test_icons_start(void *data) {
    iconFixture = (__bridge NSData *)data;
    atomic_store(&iconRequests,0);
    [NSURLProtocol registerClass:OrigamiIconProtocol.class];
}
void origami_test_icons_stop(void) { [NSURLProtocol unregisterClass:OrigamiIconProtocol.class]; iconFixture = nil; }
int origami_test_icon_requests(void) { return atomic_load(&iconRequests); }

extern void *origami_icon_fetch_protocol(void *, void *, void (*)(void *, void *), void *);
void *origami_test_icon_fetch(void *url, void *context, void (*done)(void *, void *)) {
    return origami_icon_fetch_protocol(url,context,done,(__bridge void *)OrigamiIconProtocol.class);
}

// Real WebKit cookie stores, with bounded main-run-loop pumping for completion.
bool origami_test_cookie_set(void *storeValue, const char *value) {
    WKHTTPCookieStore *store = [(__bridge WKWebsiteDataStore *)storeValue httpCookieStore];
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{
        NSHTTPCookieName: @"origami_private_fixture", NSHTTPCookieValue: @(value),
        NSHTTPCookieDomain: @"private.origami.test", NSHTTPCookiePath: @"/"
    }];
    __block BOOL done = NO;
    [store setCookie:cookie completionHandler:^{ done = YES; }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return done;
}
int origami_test_cookie_has(void *storeValue, const char *value) {
    __block BOOL done = NO, found = NO;
    [[(__bridge WKWebsiteDataStore *)storeValue httpCookieStore] getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
        for (NSHTTPCookie *cookie in cookies)
            if ([cookie.name isEqualToString:@"origami_private_fixture"] && [cookie.value isEqualToString:@(value)]) found = YES;
        done = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return done ? (found ? 1 : 0) : -1;
}
void origami_test_remove_data_store(void *identifierValue) {
    __block BOOL done = NO;
    [WKWebsiteDataStore removeDataStoreForIdentifier:(__bridge NSUUID *)identifierValue completionHandler:^(NSError *error) { (void)error; done = YES; }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
// Implements only the WKDownload messages used by the routing test.
@interface OrigamiPrivateDownloadFixture : NSObject
@property(nonatomic, strong) NSURLRequest *originalRequest;
@property(nonatomic, weak) id delegate;
@property(nonatomic, strong) NSProgress *progress;
@end
@implementation OrigamiPrivateDownloadFixture
- (void)cancel:(void (^)(NSData *))completion { completion(nil); }
@end
void *origami_test_private_download(void) {
    OrigamiPrivateDownloadFixture *download = [OrigamiPrivateDownloadFixture new];
    download.progress = [NSProgress progressWithTotalUnitCount:100];
    download.originalRequest = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://private.origami.test/secret-download"]];
    return (__bridge_retained void *)download;
}
void origami_test_progress_background(void *value, int64_t received, int64_t total) {
    NSProgress *progress = (__bridge NSProgress *)value;
    dispatch_sync(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        progress.totalUnitCount = total;
        progress.completedUnitCount = received;
    });
}

@interface OrigamiResumeWebFixture : NSObject
@property(nonatomic, strong) OrigamiPrivateDownloadFixture *download;
@property(nonatomic, copy) NSData *resumeData;
@end
@implementation OrigamiResumeWebFixture
- (void)resumeDownloadFromResumeData:(NSData *)data completionHandler:(void (^)(WKDownload *))completion {
    self.resumeData = data;
    completion((WKDownload *)self.download);
}
@end
void *origami_test_resume_web(void *download) {
    OrigamiResumeWebFixture *web = [OrigamiResumeWebFixture new];
    web.download = (__bridge OrigamiPrivateDownloadFixture *)download;
    return (__bridge_retained void *)web;
}

// A navigation response WebKit no longer has, as the navigation delegate sees
// it, for a request no page can be made to lose: WebKit loses only GET ones.
@interface OrigamiLostResponseFixture : NSObject
@property(strong) NSURLRequest *request;
@end
@implementation OrigamiLostResponseFixture
- (NSURLResponse *)response { return nil; }
- (BOOL)isForMainFrame { return YES; }
- (BOOL)canShowMIMEType { return NO; }
- (NSURLRequest *)_request { return self.request; }
@end
void *origami_test_lost_response(const char *method) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://form.origami.test/submit"]];
    request.HTTPMethod = @(method);
    OrigamiLostResponseFixture *response = [OrigamiLostResponseFixture new];
    response.request = request;
    return (__bridge_retained void *)response;
}
void *origami_test_response_policy(long *policy) {
    return (__bridge_retained void *)[^(WKNavigationResponsePolicy decided) { *policy = decided; } copy];
}

// This proxy trusts only the ephemeral loopback TLS fixture. It forwards every
// navigation callback to the real browser delegate without changing system trust.
@interface OrigamiTestTLSDelegate : NSObject <WKNavigationDelegate>
@property(strong) id<WKNavigationDelegate> next;
@property NSInteger port;
@end
@implementation OrigamiTestTLSDelegate
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.next respondsToSelector:selector];
}
- (id)forwardingTargetForSelector:(SEL)selector { return self.next; }
- (void)webView:(WKWebView *)web didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    if ([space.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]
        && space.port == self.port && ([@[@"localhost", @"127.0.0.1"] containsObject:space.host])) {
        completion(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:space.serverTrust]);
    } else {
        completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    }
}
@end
void *origami_test_tls_delegate(void *value, int port) {
    WKWebView *web = (__bridge WKWebView *)value;
    OrigamiTestTLSDelegate *delegate = [OrigamiTestTLSDelegate new];
    delegate.next = web.navigationDelegate;
    delegate.port = port;
    web.navigationDelegate = delegate;
    return (__bridge_retained void *)delegate;
}

extern const char *origami_test_fixture(void);

static const void *OrigamiServerInputKey = &OrigamiServerInputKey;
static void *startBrowserServer(int *port, BOOL tls) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@(origami_test_fixture())];
    task.arguments = tls ? @[@"serve", @"--tls"] : @[@"serve"];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"ORIGAMI_WATCH_STDIN"] = @"1";
    task.environment = env;
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) return NULL;
    [input.fileHandleForReading closeFile];
    objc_setAssociatedObject(task, OrigamiServerInputKey, input.fileHandleForWriting, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableData *line = [NSMutableData data];
    while (line.length < 16) {
        NSData *byte = [output.fileHandleForReading readDataOfLength:1];
        if (!byte.length || ((const uint8_t *)byte.bytes)[0] == '\n') break;
        [line appendData:byte];
    }
    [output.fileHandleForReading closeFile];
    *port = [[[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding] intValue];
    if (*port <= 0) { [input.fileHandleForWriting closeFile]; if (task.running) [task terminate]; [task waitUntilExit]; return NULL; }
    return (__bridge_retained void *)task;
}
void *origami_test_private_server_start(int *port) { return startBrowserServer(port, NO); }
void *origami_test_https_server_start(int *port) { return startBrowserServer(port, YES); }
void origami_test_private_server_stop(void *value) {
    NSTask *task = (__bridge_transfer NSTask *)value;
    NSFileHandle *writer = objc_getAssociatedObject(task, OrigamiServerInputKey);
    [writer closeFile];
    if (task.running) [task terminate];
    [task waitUntilExit];
}

// Drag destinations are exercised with real NSPasteboard/NSDraggingItem objects.
// Only the window-server session is replaced, keeping tests desktop-isolated.
@interface OrigamiTestDrag : NSObject
@property(strong) NSPasteboard *draggingPasteboard;
@property(strong) id draggingSource;
@property NSPoint draggingLocation;
@property NSDragOperation draggingSourceOperationMask;
@property(weak) NSWindow *draggingDestinationWindow;
@property NSInteger draggingSequenceNumber;
@property NSInteger numberOfValidItemsForDrop;
@property NSDraggingFormation draggingFormation;
@property BOOL animatesToDestination;
@property(strong) NSMutableArray<NSDraggingItem *> *items;
@end
@implementation OrigamiTestDrag
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)options forView:(NSView *)view
    classes:(NSArray<Class> *)classes searchOptions:(NSDictionary *)search usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {
    BOOL stop = NO;
    for (NSUInteger i = 0; i < self.items.count && !stop; i++) block(self.items[i], i, &stop);
}
@end

@interface NSView (OrigamiTestDragHit)
- (NSView *)_hitTest:(NSPoint *)point dragTypes:(NSSet<NSPasteboardType> *)types;
@end
void *origami_test_drag_target(void *value) {
    OrigamiTestDrag *drag = (__bridge OrigamiTestDrag *)value;
    NSView *root = drag.draggingDestinationWindow.contentView;
    NSPoint point = [root.superview convertPoint:drag.draggingLocation fromView:nil];
    return (__bridge void *)[root _hitTest:&point dragTypes:[NSSet setWithArray:drag.draggingPasteboard.types]];
}

void *origami_test_drag_create(void *stripValue, void *sourceValue, void *filesValue, double x) {
    NSView *strip = (__bridge NSView *)stripValue;
    NSButton *source = (__bridge NSButton *)sourceValue;
    NSArray *files = (__bridge NSArray *)filesValue;
    OrigamiTestDrag *drag = [OrigamiTestDrag new];
    drag.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    drag.draggingLocation = [strip convertPoint:NSMakePoint(x, 20) toView:nil];
    drag.draggingDestinationWindow = strip.window;
    drag.draggingSequenceNumber = 1;
    drag.draggingSource = source;
    drag.draggingSourceOperationMask = source ? NSDragOperationMove : NSDragOperationCopy;
    drag.items = [NSMutableArray array];
    if (source) {
        [drag.draggingPasteboard setString:[source valueForKey:@"tabIdentifier"] forType:@"org.libred.origami.tab"];
    } else {
        [drag.draggingPasteboard writeObjects:files];
        for (NSURL *url in files) [drag.items addObject:[[NSDraggingItem alloc] initWithPasteboardWriter:url]];
    }
    return (__bridge_retained void *)drag;
}
void origami_test_drag_location(void *value, void *viewValue, double x, double y) {
    OrigamiTestDrag *drag = (__bridge OrigamiTestDrag *)value;
    NSView *view = (__bridge NSView *)viewValue;
    drag.draggingLocation = [view convertPoint:NSMakePoint(x, y) toView:nil];
}
void origami_test_drag_file_urls_only(void *value, void *urlsValue) {
    OrigamiTestDrag *drag = (__bridge OrigamiTestDrag *)value;
    NSMutableArray *items = [NSMutableArray array];
    for (NSURL *url in (__bridge NSArray *)urlsValue) {
        NSPasteboardItem *item = [NSPasteboardItem new];
        [item setString:url.absoluteString forType:NSPasteboardTypeFileURL];
        [items addObject:item];
    }
    [drag.draggingPasteboard clearContents];
    [drag.draggingPasteboard writeObjects:items];
}
void origami_test_drag_dispose(void *value) {
    OrigamiTestDrag *drag = (__bridge_transfer OrigamiTestDrag *)value;
    [drag.draggingPasteboard releaseGlobally];
}
bool origami_test_drag_images(void *value) {
    OrigamiTestDrag *drag = (__bridge OrigamiTestDrag *)value;
    for (NSDraggingItem *item in drag.items) {
        if (item.draggingFrame.size.width != 234 || item.draggingFrame.size.height != 30 || !item.imageComponents.count) return false;
    }
    return drag.items.count > 0;
}

@interface OrigamiTestDragSession : NSObject
@property BOOL animatesToStartingPositionsOnCancelOrFail;
@property(strong) NSArray<NSDraggingItem *> *items;
@property(strong) id source;
@property NSPoint draggingLocation;
@end
@implementation OrigamiTestDragSession
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)options forView:(NSView *)view
    classes:(NSArray<Class> *)classes searchOptions:(NSDictionary *)search usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {
    BOOL stop = NO;
    for (NSUInteger i = 0; i < self.items.count && !stop; i++) block(self.items[i], i, &stop);
}
@end
@interface NSObject (OrigamiTestTabPreview)
- (void)setContentsDragPreview:(BOOL)contents;
@end
static NSUInteger tabDragStarts;
static OrigamiTestDragSession *tabDragSession;
static id captureTabDrag(id source, SEL selector, NSArray *items, NSEvent *event, id sessionSource) {
    NSDraggingItem *item = items.firstObject;
    if (sessionSource == source && items.count == 1 && item.imageComponents.count &&
        [item.item stringForType:@"org.libred.origami.tab"].length) tabDragStarts++;
    tabDragSession = [OrigamiTestDragSession new];
    tabDragSession.items = items;
    tabDragSession.source = source;
    tabDragSession.draggingLocation = [((NSView *)source).window convertPointToScreen:event.locationInWindow];
    tabDragSession.animatesToStartingPositionsOnCancelOrFail = YES;
    [(id<NSDraggingSource>)source draggingSession:(id)tabDragSession willBeginAtPoint:NSZeroPoint];
    return tabDragSession;
}
void origami_test_tab_drag_end(void *value, bool dropped) {
    [(__bridge id<NSDraggingSource>)value draggingSession:nil endedAtPoint:NSZeroPoint
        operation:dropped ? NSDragOperationMove : NSDragOperationNone];
}
bool origami_test_tab_drag_start(void *value) {
    NSButton *button = (__bridge NSButton *)value;
    Class original = object_getClass(button);
    Class testClass = NSClassFromString(@"OrigamiTestTabButton");
    if (!testClass) {
        testClass = objc_allocateClassPair(original, "OrigamiTestTabButton", 0);
        SEL selector = @selector(beginDraggingSessionWithItems:event:source:);
        class_addMethod(testClass, selector, (IMP)captureTabDrag, method_getTypeEncoding(class_getInstanceMethod(original, selector)));
        objc_registerClassPair(testClass);
    }
    object_setClass(button, testClass);
    NSPoint point = [button convertPoint:NSMakePoint(80, 15) toView:nil];
    NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0 timestamp:0
        windowNumber:button.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    point.x += 20;
    NSEvent *drag = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:point modifierFlags:0 timestamp:0.01
        windowNumber:button.window.windowNumber context:nil eventNumber:2 clickCount:1 pressure:1];
    NSUInteger before = tabDragStarts;
    [NSApp postEvent:drag atStart:YES];
    [button mouseDown:down];
    object_setClass(button, original);
    return tabDragStarts == before + 1 && !tabDragSession.animatesToStartingPositionsOnCancelOrFail
        && origami_test_desktop_isolated();
}

bool origami_test_tab_ghost_pixels(void *value) {
    NSImage *image = [(__bridge id)value valueForKey:@"dragTabImage"];
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    if (!rep || !rep.hasAlpha || image.size.height != 30) return false;
    // Corners stay transparent; empty capsule pixels must not contain a
    // flattened opaque window backdrop. Sample below the title and favicon.
    for (NSNumber *x in @[@0, @(rep.pixelsWide - 1)]) {
        for (NSNumber *y in @[@0, @(rep.pixelsHigh - 1)]) {
            if ([rep colorAtX:x.integerValue y:y.integerValue].alphaComponent > 0.1) return false;
        }
    }
    NSInteger y = (NSInteger)(rep.pixelsHigh * 27.0 / image.size.height);
    for (NSInteger x = rep.pixelsWide / 3; x < rep.pixelsWide * 2 / 3; x++) {
        CGFloat alpha = [rep colorAtX:x y:y].alphaComponent;
        if (alpha < 0.25 || alpha > 0.9) return false;
    }
    // Fading the whole snapshot would also fade the foreground. The fixture's
    // real favicon must retain opaque pixels inside its 16-point glyph.
    NSUInteger opaque = 0;
    for (NSInteger y = rep.pixelsHigh / 3; y < rep.pixelsHigh * 2 / 3; y++) {
        for (NSInteger x = 13 * rep.pixelsWide / image.size.width; x < 25 * rep.pixelsWide / image.size.width; x++) {
            if ([rep colorAtX:x y:y].alphaComponent > 0.95) opaque++;
        }
    }
    return opaque >= 20;
}

bool origami_test_tab_drag_fixed_size(void *value, bool contentsAllowed) {
    id<NSDraggingSource> source = (__bridge id<NSDraggingSource>)value;
    NSImage *image = [(id)source valueForKey:@"dragImage"];
    NSSize size = image.size;
    NSPoint grab = [[(id)source valueForKey:@"dragGrabOffset"] pointValue];
    NSView *cell = [(__bridge id)value valueForKey:@"draggedCell"];
    if (size.width != cell.bounds.size.width || size.height != 30) return false;
    // Native source movement callbacks are the same over tabs, page content,
    // and outside the source window/application. Never post global input.
    NSPoint points[] = {NSMakePoint(80, 20), NSMakePoint(600, 400), NSMakePoint(-1000, -1000), NSMakePoint(10000, 10000)};
    for (NSUInteger i = 0; i < sizeof(points) / sizeof(points[0]); i++) {
        tabDragSession.draggingLocation = points[i];
        // Use the session's cursor coordinates, regardless of image-origin
        // coordinates supplied with a movement callback.
        [source draggingSession:(id)tabDragSession movedToPoint:NSMakePoint(points[i].x - 40, points[i].y - 20)];
        NSRect frame = [[(id)source valueForKey:@"dragFrame"] rectValue];
        if (contentsAllowed) {
            if (frame.size.width != 320 || frame.size.height != 220 || frame.origin.x != points[i].x - 160
                || frame.origin.y != points[i].y - 205) return false;
            if ([(id)source valueForKey:@"dragImage"] != [(id)source valueForKey:@"contentsPreview"]) return false;
        } else {
            if (!NSEqualSizes(frame.size, size) || frame.origin.x != points[i].x - grab.x
                || frame.origin.y != points[i].y - grab.y) return false;
            if ([(id)source valueForKey:@"dragImage"] != image || [[(id)source valueForKey:@"dragShowingContents"] boolValue]) return false;
        }
        // AppKit may retain cached component copies on the original item;
        // a nil provider is the documented way to hide its native drag image.
        for (NSDraggingItem *item in tabDragSession.items) if (item.imageComponentsProvider) return false;
    }
    [(id)source setContentsDragPreview:NO];
    NSRect tabFrame = [[(id)source valueForKey:@"dragFrame"] rectValue];
    if (!NSEqualSizes(tabFrame.size, size) || [(id)source valueForKey:@"dragImage"] != image) return false;
    return origami_test_desktop_isolated();
}

bool origami_test_tab_preview_contents(void *value) {
    NSImage *image = [(__bridge id)value valueForKey:@"contentsPreview"];
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    if (!rep || image.size.width != 320 || image.size.height != 220) return false;
    // Page pixels must reach the top of the preview too: no extra title bar.
    for (NSNumber *y in @[@12, @(rep.pixelsHigh / 2)]) {
        NSColor *pixel = [[rep colorAtX:rep.pixelsWide - 20 y:y.integerValue] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
        if (pixel.alphaComponent <= 0.9 || pixel.blueComponent <= pixel.redComponent + 0.3) return false;
    }
    return true;
}

void origami_test_tab_drag_release(void *value, double x, double y, bool escape) {
    id<NSDraggingSource> source = (__bridge id<NSDraggingSource>)value;
    tabDragSession.draggingLocation = NSMakePoint(x, y);
    [source draggingSession:(id)tabDragSession movedToPoint:NSMakePoint(x, y)];
    [(id)source setValue:@(escape) forKey:@"dragCancelledByEscape"];
    [source draggingSession:(id)tabDragSession endedAtPoint:NSMakePoint(x, y) operation:NSDragOperationNone];
}

void origami_test_tab_drag_move(void *value, void *viewValue, double x, double y) {
    id<NSDraggingSource> source = (__bridge id<NSDraggingSource>)value;
    NSView *view = (__bridge NSView *)viewValue;
    NSPoint point = NSMakePoint(x, y);
    if (view) point = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
    tabDragSession.draggingLocation = point;
    [source draggingSession:(id)tabDragSession movedToPoint:point];
}

static char fullscreenStateKey;
static NSInteger (*originalFullscreenState)(id, SEL);
static NSInteger testFullscreenState(id web, SEL selector) {
    NSNumber *state = objc_getAssociatedObject(web, &fullscreenStateKey);
    return state ? state.integerValue : originalFullscreenState(web, selector);
}
void origami_test_web_fullscreen_state(void *value, NSInteger state) {
    WKWebView *web = (__bridge WKWebView *)value;
    if (!originalFullscreenState) {
        Class base = NSClassFromString(@"OrigamiWebView");
        Method method = class_getInstanceMethod(base, @selector(fullscreenState));
        originalFullscreenState = (void *)method_getImplementation(method);
        class_addMethod(base, @selector(fullscreenState), (IMP)testFullscreenState, method_getTypeEncoding(method));
    }
    // Keep KVO's isa subclass intact across repeated fullscreen transitions.
    [web willChangeValueForKey:@"fullscreenState"];
    objc_setAssociatedObject(web, &fullscreenStateKey, @(state), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [web didChangeValueForKey:@"fullscreenState"];
}

// Process-local foreground simulation; never orders or activates a test window.
static BOOL activityFixtureEnabled, activityFixtureActive, activityFixtureVisible;
static __weak NSWindow *activityFixtureWindow;
static BOOL (*activityOriginalActive)(id, SEL);
static NSWindow *(*activityOriginalKey)(id, SEL);
static BOOL (*activityOriginalVisible)(id, SEL);
static NSUInteger (*activityOriginalOcclusion)(id, SEL);
static BOOL activityTestActive(id self, SEL cmd) {
    return activityFixtureEnabled ? activityFixtureActive : activityOriginalActive(self, cmd);
}
static NSWindow *activityTestKey(id self, SEL cmd) {
    return activityFixtureEnabled ? activityFixtureWindow : activityOriginalKey(self, cmd);
}
static BOOL activityTestVisible(id self, SEL cmd) {
    return activityFixtureEnabled && self == activityFixtureWindow ? activityFixtureVisible : activityOriginalVisible(self, cmd);
}
static NSUInteger activityTestOcclusion(id self, SEL cmd) {
    return activityFixtureEnabled && self == activityFixtureWindow ? (activityFixtureVisible ? NSWindowOcclusionStateVisible : 0) : activityOriginalOcclusion(self, cmd);
}
void origami_test_activity_state(void *value, bool active, bool visible) {
    if (!activityOriginalActive) {
        Class app = NSApplication.class;
        Class window = NSClassFromString(@"OrigamiWindow");
        activityOriginalActive = (void *)class_getMethodImplementation(app, @selector(isActive));
        activityOriginalKey = (void *)class_getMethodImplementation(app, @selector(keyWindow));
        activityOriginalVisible = (void *)class_getMethodImplementation(window, @selector(isVisible));
        activityOriginalOcclusion = (void *)class_getMethodImplementation(window, @selector(occlusionState));
        class_replaceMethod(app, @selector(isActive), (IMP)activityTestActive, "B@:");
        class_replaceMethod(app, @selector(keyWindow), (IMP)activityTestKey, "@@:");
        class_replaceMethod(window, @selector(isVisible), (IMP)activityTestVisible, "B@:");
        class_replaceMethod(window, @selector(occlusionState), (IMP)activityTestOcclusion, "Q@:");
    }
    activityFixtureEnabled = YES;
    activityFixtureActive = active;
    activityFixtureVisible = visible;
    activityFixtureWindow = (__bridge NSWindow *)value;
}
void origami_test_activity_reset(void) {
    activityFixtureEnabled = NO;
    activityFixtureWindow = nil;
}
void origami_test_activity_input(void *value) {
    NSWindow *window = (__bridge NSWindow *)value;
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
        context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:56];
    [NSApp sendEvent:event];
}

// Keep real archive creation and print-operation construction, intercepting only
// system dialog presentation so document shortcut tests stay off the desktop.
static NSSavePanel *documentSavePanel;
static NSURL *documentSaveURL;
static void (^documentSaveCompletion)(NSModalResponse);
static NSPrintOperation *documentPrintOperation;
static NSWindow *documentPrintWindow;
static Class documentPrintClass;
static IMP documentOriginalSaveBegin, documentOriginalSaveURL, documentOriginalPrintRun, documentOriginalAlertBegin;
static NSString *documentAlertMessage;
static void documentAlertBegin(NSAlert *alert, SEL cmd, NSWindow *window, void (^completion)(NSModalResponse)) {
    documentAlertMessage = alert.messageText;
}
static void documentSaveBegin(NSSavePanel *panel, SEL cmd, NSWindow *window, void (^completion)(NSModalResponse)) {
    NSCAssert(!documentSaveCompletion, @"Finish the previous document save first");
    documentSavePanel = panel;
    documentSaveCompletion = [completion copy];
}
static NSURL *documentSelectedSaveURL(NSSavePanel *panel, SEL cmd) {
    if (panel == documentSavePanel) return documentSaveURL;
    return ((NSURL *(*)(id, SEL))documentOriginalSaveURL)(panel, cmd);
}
static void documentPrintRun(NSPrintOperation *operation, SEL cmd, NSWindow *window, id delegate, SEL done, void *context) {
    documentPrintOperation = operation;
    documentPrintWindow = window;
}
void origami_test_documents_install(void *view, bool enabled) {
    SEL begin = @selector(beginSheetModalForWindow:completionHandler:);
    SEL url = @selector(URL);
    SEL print = @selector(runOperationModalForWindow:delegate:didRunSelector:contextInfo:);
    if (enabled) {
        Method beginMethod = class_getInstanceMethod(NSSavePanel.class, begin);
        Method urlMethod = class_getInstanceMethod(NSSavePanel.class, url);
        NSPrintOperation *operation = [(__bridge WKWebView *)view printOperationWithPrintInfo:[NSPrintInfo.sharedPrintInfo copy]];
        documentPrintClass = object_getClass(operation);
        Method printMethod = class_getInstanceMethod(documentPrintClass, print);
        documentOriginalSaveBegin = method_getImplementation(beginMethod);
        documentOriginalSaveURL = method_getImplementation(urlMethod);
        documentOriginalPrintRun = method_getImplementation(printMethod);
        Method alertMethod = class_getInstanceMethod(NSAlert.class, begin);
        documentOriginalAlertBegin = method_getImplementation(alertMethod);
        class_replaceMethod(NSAlert.class, begin, (IMP)documentAlertBegin, method_getTypeEncoding(alertMethod));
        class_replaceMethod(NSSavePanel.class, begin, (IMP)documentSaveBegin, method_getTypeEncoding(beginMethod));
        class_replaceMethod(NSSavePanel.class, url, (IMP)documentSelectedSaveURL, method_getTypeEncoding(urlMethod));
        class_replaceMethod(documentPrintClass, print, (IMP)documentPrintRun, method_getTypeEncoding(printMethod));
    } else {
        NSCAssert(!documentSaveCompletion, @"Unfinished document save");
        class_replaceMethod(NSSavePanel.class, begin, documentOriginalSaveBegin, "v@:@@?");
        class_replaceMethod(NSSavePanel.class, url, documentOriginalSaveURL, "@@:");
        class_replaceMethod(documentPrintClass, print, documentOriginalPrintRun, "v@:@@:^v");
        class_replaceMethod(NSAlert.class, begin, documentOriginalAlertBegin, "v@:@@?");
        documentAlertMessage = nil;
        documentPrintOperation = nil;
        documentPrintWindow = nil;
    }
}
void *origami_test_document_save_panel(void) { return (__bridge void *)documentSavePanel; }
// Returns and clears the message of the last error alert a document action showed.
void *origami_test_document_alert(void) {
    NSString *message = documentAlertMessage;
    documentAlertMessage = nil;
    return (__bridge_retained void *)message;
}
void origami_test_document_save_complete(void *url, bool accepted) {
    NSCAssert(documentSaveCompletion, @"No document save pending");
    documentSaveURL = (__bridge NSURL *)url;
    void (^completion)(NSModalResponse) = documentSaveCompletion;
    documentSaveCompletion = nil;
    completion(accepted ? NSModalResponseOK : NSModalResponseCancel);
    documentSaveURL = nil;
    documentSavePanel = nil;
}
void *origami_test_document_print_window(void) { return (__bridge void *)documentPrintWindow; }
bool origami_test_document_print_panel(void) { return documentPrintOperation.showsPrintPanel; }
