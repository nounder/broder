#import <WebKit/WebKit.h>
#import <CoreLocation/CoreLocation.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Geolocation waits for document visibility. Give WebKit a logically visible
// host while the real window remains unordered and presentation stays guarded.
static char permissionVisibilityKey;
static BOOL (*originalVisible)(id, SEL);
static NSUInteger (*originalOcclusion)(id, SEL);
static BOOL permissionWindowVisible(id window, SEL selector) {
    return objc_getAssociatedObject(window, &permissionVisibilityKey) ? YES : originalVisible(window, selector);
}
static NSUInteger permissionWindowOcclusion(id window, SEL selector) {
    return objc_getAssociatedObject(window, &permissionVisibilityKey) ? NSWindowOcclusionStateVisible : originalOcclusion(window, selector);
}
void origami_test_permission_visibility(void *value, bool enabled) {
    NSWindow *window = (__bridge NSWindow *)value;
    if (!originalVisible) {
        Class cls = NSClassFromString(@"OrigamiWindow");
        Method visible = class_getInstanceMethod(cls, @selector(isVisible));
        Method occlusion = class_getInstanceMethod(cls, @selector(occlusionState));
        originalVisible = (void *)method_getImplementation(visible);
        originalOcclusion = (void *)method_getImplementation(occlusion);
        class_addMethod(cls, @selector(isVisible), (IMP)permissionWindowVisible, method_getTypeEncoding(visible));
        class_addMethod(cls, @selector(occlusionState), (IMP)permissionWindowOcclusion, method_getTypeEncoding(occlusion));
    }
    objc_setAssociatedObject(window, &permissionVisibilityKey, enabled ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:window];
}

// Invoke native delegate blocks without starting devices or changing TCC.
@interface OrigamiTestPermissionOrigin : NSObject
@property(copy) NSString *protocol;
@property(copy) NSString *host;
@property NSInteger port;
@end
@implementation OrigamiTestPermissionOrigin
@end

void origami_test_permission_call(void *webValue, void *urlValue, void *nameValue,
    NSInteger type, void *context, void (*done)(void *, long)) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    NSURL *url = (__bridge NSURL *)urlValue;
    OrigamiTestPermissionOrigin *origin = [OrigamiTestPermissionOrigin new];
    origin.protocol = url.scheme;
    origin.host = url.host;
    origin.port = url.port.integerValue;
    void (^completion)(WKPermissionDecision) = ^(WKPermissionDecision decision) { done(context, decision); };
    if (type == -1) {
        SEL selector = NSSelectorFromString(@"_webView:queryPermission:forOrigin:completionHandler:");
        ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(web.UIDelegate, selector, web,
            (__bridge NSString *)nameValue, origin, completion);
    } else if (type < 3) {
        [web.UIDelegate webView:web requestMediaCapturePermissionForOrigin:(id)origin
            initiatedByFrame:nil type:(WKMediaCaptureType)type decisionHandler:completion];
    } else {
        [web.UIDelegate webView:web requestGeolocationPermissionForOrigin:(id)origin
            initiatedByFrame:nil decisionHandler:completion];
    }
}

// A frame as the delegate reads one when a page shows a message: its origin,
// its address and whether it is the page's main frame.
@interface OrigamiTestMessageFrame : NSObject
@property(strong) OrigamiTestPermissionOrigin *securityOrigin;
@property(strong) NSURLRequest *request;
@property(getter=isMainFrame) BOOL mainFrame;
@end
@implementation OrigamiTestMessageFrame
@end

// Shows a page's alert (0), confirm (1) or prompt (2) from a frame at `url`.
// `done` gets whether it was accepted; an alert reports 0 either way.
void origami_test_message_call(void *webValue, void *urlValue, bool mainFrame, NSInteger kind,
    void *context, void (*done)(void *, long)) {
    WKWebView *web = (__bridge WKWebView *)webValue;
    NSURL *url = (__bridge NSURL *)urlValue;
    OrigamiTestPermissionOrigin *origin = [OrigamiTestPermissionOrigin new];
    origin.protocol = url.scheme;
    origin.host = url.host;
    origin.port = url.port.integerValue;
    OrigamiTestMessageFrame *frame = [OrigamiTestMessageFrame new];
    frame.securityOrigin = origin;
    frame.request = [NSURLRequest requestWithURL:url];
    frame.mainFrame = mainFrame;
    if (kind == 0) {
        [web.UIDelegate webView:web runJavaScriptAlertPanelWithMessage:@"Message" initiatedByFrame:(id)frame
            completionHandler:^{ done(context, 0); }];
    } else if (kind == 1) {
        [web.UIDelegate webView:web runJavaScriptConfirmPanelWithMessage:@"Message" initiatedByFrame:(id)frame
            completionHandler:^(BOOL accepted) { done(context, accepted); }];
    } else {
        [web.UIDelegate webView:web runJavaScriptTextInputPanelWithPrompt:@"Message" defaultText:@"" initiatedByFrame:(id)frame
            completionHandler:^(NSString *text) { done(context, text != nil); }];
    }
}

// Replace only the hardware boundary. WebKit must use the production provider
// installed by configureWeb; this test must never install a WebKit provider.
static NSInteger locationMode;
static NSUInteger locationStarts, locationStops, authorizationRequests;
static CLLocationAccuracy lastAccuracy;
@interface OrigamiTestLocationManager : NSObject
@property(weak) id<CLLocationManagerDelegate> delegate;
@property CLLocationAccuracy desiredAccuracy;
@property BOOL running;
@property NSUInteger generation;
- (CLAuthorizationStatus)authorizationStatus;
- (void)requestWhenInUseAuthorization;
- (void)startUpdatingLocation;
- (void)stopUpdatingLocation;
@end
@implementation OrigamiTestLocationManager
- (CLAuthorizationStatus)authorizationStatus {
    if (locationMode == 1) return kCLAuthorizationStatusDenied;
    if (locationMode == 3) return kCLAuthorizationStatusNotDetermined;
    return kCLAuthorizationStatusAuthorized;
}
- (void)requestWhenInUseAuthorization {
    authorizationRequests += 1;
    dispatch_async(dispatch_get_main_queue(), ^{
        locationMode = 0;
        [self.delegate locationManagerDidChangeAuthorization:(id)self];
    });
}
- (void)startUpdatingLocation {
    self.running = YES;
    self.generation += 1;
    NSUInteger generation = self.generation;
    locationStarts += 1;
    lastAccuracy = self.desiredAccuracy;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.running || self.generation != generation) return;
        if (locationMode == 2) {
            [self.delegate locationManager:(id)self didFailWithError:[NSError errorWithDomain:kCLErrorDomain code:kCLErrorNetwork userInfo:nil]];
            return;
        }
        if (locationMode == 4)
            [self.delegate locationManager:(id)self didFailWithError:[NSError errorWithDomain:kCLErrorDomain code:kCLErrorLocationUnknown userInfo:nil]];
        CLLocation *location = [[CLLocation alloc] initWithCoordinate:CLLocationCoordinate2DMake(52.2297, 21.0122)
            altitude:100 horizontalAccuracy:5 verticalAccuracy:10 timestamp:NSDate.date];
        [self.delegate locationManager:(id)self didUpdateLocations:@[location]];
    });
}
- (void)stopUpdatingLocation {
    if (self.running) locationStops += 1;
    self.running = NO;
    self.generation += 1;
}
@end
static id makeTestLocationManager(id provider, SEL selector) { return [OrigamiTestLocationManager new]; }
static BOOL locationServicesEnabled(id cls, SEL selector) { return locationMode != 5; }
static IMP originalFactory, originalServices;
bool origami_test_location_source(bool enabled) {
    Class provider = NSClassFromString(@"OrigamiLocationProvider");
    if (!provider) return false;
    Method factory = class_getInstanceMethod(provider, NSSelectorFromString(@"makeLocationManager"));
    Method services = class_getClassMethod(CLLocationManager.class, @selector(locationServicesEnabled));
    if (enabled) {
        originalFactory = method_setImplementation(factory, (IMP)makeTestLocationManager);
        originalServices = method_setImplementation(services, (IMP)locationServicesEnabled);
        locationMode = 0;
        locationStarts = locationStops = authorizationRequests = 0;
    } else {
        method_setImplementation(factory, originalFactory);
        method_setImplementation(services, originalServices);
    }
    return true;
}
void origami_test_location_mode(NSInteger mode) { locationMode = mode; }
NSUInteger origami_test_location_starts(void) { return locationStarts; }
NSUInteger origami_test_location_stops(void) { return locationStops; }
NSUInteger origami_test_location_authorization_requests(void) { return authorizationRequests; }
bool origami_test_location_high_accuracy(void) { return lastAccuracy == kCLLocationAccuracyBest; }
