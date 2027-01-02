#import <WebKit/WebKit.h>

// Tokens own their registrations and observed object. Queued delivery owns the
// token, never the Zig context; invalidation revokes that context before teardown.
@interface OrigamiObservation : NSObject
@property(nonatomic, strong) NSObject *object;
@property(nonatomic, copy) NSArray<NSString *> *keys;
@property(nonatomic) void *context;
@property(nonatomic) void (*callback)(void *, void *, unsigned);
@property(nonatomic) unsigned pending;
- (void)enqueue:(unsigned)flags;
- (void)invalidate;
@end

@implementation OrigamiObservation
- (void)enqueue:(unsigned)flags {
    @synchronized (self) {
        if (!_callback) return;
        BOOL scheduled = _pending != 0;
        _pending |= flags;
        if (scheduled) return;
    }
    // NSProgress may notify on a worker thread. Always defer WebKit notifications
    // too: fullscreen hierarchy changes must finish before Origami touches views.
    dispatch_async(dispatch_get_main_queue(), ^{
        unsigned changes;
        @synchronized (self) {
            changes = self.pending;
            self.pending = 0;
            if (!self.callback) return;
        }
        self.callback(self.context, (__bridge void *)self.object, changes);
    });
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object
                       change:(NSDictionary *)change context:(void *)context {
    if (context != (__bridge void *)self) {
        [super observeValueForKeyPath:key ofObject:object change:change context:context];
        return;
    }
    [self enqueue:[key isEqualToString:@"fullscreenState"] ? 2 :
                  [key isEqualToString:@"_isPlayingAudio"] ? 4 : 1];
}
- (void)invalidate {
    NSCAssert(NSThread.isMainThread, @"Observation teardown must run on the main thread");
    @synchronized (self) {
        _callback = NULL;
        _context = NULL;
    }
    for (NSString *key in _keys)
        [_object removeObserver:self forKeyPath:key context:(__bridge void *)self];
    _keys = nil;
    _object = nil;
}
@end

static void *observe(NSObject *object, NSArray<NSString *> *keys, void *context,
                     void (*callback)(void *, void *, unsigned)) {
    NSCAssert(NSThread.isMainThread, @"Observation setup must run on the main thread");
    OrigamiObservation *token = [OrigamiObservation new];
    token.object = object;
    token.keys = keys;
    token.context = context;
    token.callback = callback;
    for (NSString *key in keys)
        [object addObserver:token forKeyPath:key options:0 context:(__bridge void *)token];
    [token enqueue:1]; // Capture initial state, after the owner has registered it.
    return (__bridge_retained void *)token;
}

void *origami_observe_web(void *web, void *context, void (*callback)(void *, void *, unsigned)) {
    WKWebView *view = (__bridge WKWebView *)web;
    NSArray *keys = @[@"URL", @"title", @"loading", @"canGoBack", @"canGoForward", @"fullscreenState"];
    // WebKit's native audible state includes subframes and Web Audio. Its KVO
    // notification uses the getter name, not the _playingAudio property name.
    if ([view respondsToSelector:NSSelectorFromString(@"_isPlayingAudio")])
        keys = [keys arrayByAddingObject:@"_isPlayingAudio"];
    return observe(view, keys, context, callback);
}
void *origami_observe_progress(void *progress, void *context, void (*callback)(void *, void *, unsigned)) {
    return observe((__bridge NSProgress *)progress,
                   @[@"completedUnitCount", @"totalUnitCount", @"fractionCompleted"], context, callback);
}
void origami_observation_stop(void *value) {
    if (!value) return;
    OrigamiObservation *token = (__bridge_transfer OrigamiObservation *)value;
    [token invalidate];
}
