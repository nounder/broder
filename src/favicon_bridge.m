// NSURLSession delegate/block ownership and image decoding boundary.
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

// A fully transparent icon shows nothing. Treat it as a failed candidate so
// the next icon wins.
static NSImage *visibleIcon(CGImageRef bitmap) {
    if (!bitmap) return nil;
    uint8_t alpha[32 * 32] = {0};
    CGContextRef context = CGBitmapContextCreate(alpha, 32, 32, 8, 32, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context) return nil;
    CGContextDrawImage(context, CGRectMake(0, 0, 32, 32), bitmap);
    CGContextRelease(context);
    for (size_t i = 0; i < sizeof(alpha); i++) {
        if (alpha[i]) return [[NSImage alloc] initWithCGImage:bitmap size:NSMakeSize(16,16)];
    }
    return nil;
}

// A page chooses these bytes and they are decoded here, in the browser
// process. Only the formats sites serve as icons get a decoder; macOS has
// dozens more, and SVG has a renderer of its own.
static BOOL servedAsIcon(CGImageSourceRef source) {
    NSString *type = (__bridge NSString *)CGImageSourceGetType(source);
    return type && [@[@"public.png", @"com.microsoft.ico", @"public.jpeg", @"com.compuserve.gif", @"org.webmproject.webp"] containsObject:type];
}

static NSImage *decode(NSData *data) {
    if (!data.length || data.length > 256 * 1024) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    CGImageRef bitmap = source && servedAsIcon(source) ? CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @32,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES}) : NULL;
    if (source) CFRelease(source);
    NSImage *result = visibleIcon(bitmap);
    CGImageRelease(bitmap);
    return result;
}
@interface OrigamiIconRequest : NSObject <NSURLSessionDataDelegate>
@property(strong) NSMutableData *data;
@property void *context;
@property void (*done)(void *, void *);
@end
@implementation OrigamiIconRequest
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    BOOL valid = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200 && response.expectedContentLength <= 256 * 1024;
    completion(valid ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (self.data.length + data.length > 256 * 1024) { [task cancel]; return; }
    [self.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSImage *image = error ? nil : decode(self.data);
    dispatch_async(dispatch_get_main_queue(), ^{ self.done(self.context, (__bridge void *)image); });
    [session finishTasksAndInvalidate];
}
@end
void *origami_icon_fetch_protocol(void *url, void *context, void (*done)(void *, void *), void *protocol) {
    OrigamiIconRequest *delegate = [OrigamiIconRequest new];
    delegate.context = context;
    delegate.done = done;
    delegate.data = [NSMutableData data];
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    if (protocol) configuration.protocolClasses = @[(__bridge Class)protocol];
    configuration.URLCache = nil;
    configuration.HTTPCookieStorage = nil;
    configuration.URLCredentialStorage = nil;
    configuration.HTTPShouldSetCookies = NO;
    // A stalled candidate blocks the site's other icons and occupies one of
    // the session's four shared slots. Give another candidate a chance soon.
    configuration.timeoutIntervalForRequest = 4;
    configuration.timeoutIntervalForResource = 6;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:delegate delegateQueue:nil];
    [[session dataTaskWithURL:(__bridge NSURL *)url] resume];
    return (__bridge_retained void *)session;
}
void *origami_icon_fetch(void *url, void *context, void (*done)(void *, void *)) {
    return origami_icon_fetch_protocol(url, context, done, NULL);
}
void *origami_icon_decode(void *data) { return (__bridge_retained void *)decode((__bridge NSData *)data); }

// WebKit groups its icon offers around the end of parsing. Use just the best
// tab-sized one. Every offer must be answered, including on navigation away.
@interface WKWebView (OrigamiIconLoading)
- (void)_setIconLoadingDelegate:(id)delegate;
@end
@protocol OrigamiLinkIcon <NSObject>
@property (readonly) NSURL *url;
@property (readonly) NSInteger iconType;
@property (readonly) NSNumber *size;
@property (readonly) NSString *mimeType;
@end

typedef void (^IconDecision)(void (^)(NSData *));
typedef void (*IconDone)(void *, void *);
extern void origami_web_icon(void *web, void *url, void *choice);

@interface OrigamiWebIcon : NSObject
@property(copy) IconDecision decide;
@property(strong) NSURL *url;
@property NSInteger rank;
@property(copy) void (^finish)(NSImage *);
@end
@implementation OrigamiWebIcon
- (void)dealloc {
    if (_decide) _decide(nil);
}
// Keep the same cancellation contract as the URL session fetcher. A view
// can disappear before WebKit delivers its icon data.
- (void)invalidateAndCancel {
    if (self.finish) self.finish(nil);
}
- (void)start:(void *)context done:(IconDone)done {
    __weak OrigamiWebIcon *weakIcon = self;
    self.finish = ^(NSImage *image) {
        weakIcon.finish = nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(context, (__bridge void *)image); });
    };
    self.decide(^(NSData *data) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSImage *image = decode(data);
            dispatch_async(dispatch_get_main_queue(), ^{
                OrigamiWebIcon *icon = weakIcon;
                if (icon.finish) icon.finish(image);
            });
        });
    });
    self.decide = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakIcon invalidateAndCancel];
    });
}
@end

void origami_web_icon_start(OrigamiWebIcon *icon, void *context, IconDone done) {
    [icon start:context done:done];
}

@interface OrigamiIconLoader : NSObject
@property(strong) OrigamiWebIcon *best;
@end
@implementation OrigamiIconLoader
- (void)webView:(WKWebView *)web shouldLoadIconWithParameters:(id<OrigamiLinkIcon>)link completionHandler:(IconDecision)decide {
    if (![link respondsToSelector:@selector(url)] || ![link respondsToSelector:@selector(iconType)] ||
        ![link respondsToSelector:@selector(size)] || ![link respondsToSelector:@selector(mimeType)] ||
        link.iconType != 0 || ![@[@"http", @"https"] containsObject:link.url.scheme.lowercaseString] ||
        // An SVG would be fetched only to be refused; see servedAsIcon.
        [link.mimeType isEqualToString:@"image/svg+xml"] || [link.url.pathExtension.lowercaseString isEqualToString:@"svg"]) {
        decide(nil);
        return;
    }
    NSInteger size = link.size.integerValue;
    NSInteger rank = size == 32 ? 0 : size == 16 ? 1 : size == 0 ? 2 : 3;
    if (self.best && self.best.rank <= rank) {
        decide(nil);
        return;
    }
    if (!self.best) {
        __weak WKWebView *weakWeb = web;
        NSURL *document = web.URL;
        dispatch_async(dispatch_get_main_queue(), ^{
            WKWebView *owner = weakWeb;
            OrigamiWebIcon *choice = self.best;
            self.best = nil;
            if (choice && [owner.URL isEqual:document]) origami_web_icon((__bridge void *)owner, (__bridge void *)choice.url, (__bridge void *)choice);
        });
    }
    OrigamiWebIcon *icon = [OrigamiWebIcon new];
    icon.url = link.url;
    icon.rank = rank;
    icon.decide = decide;
    self.best = icon;
}
@end

static char iconLoaderKey;
void origami_web_icons_attach(WKWebView *web) {
    if (![web respondsToSelector:@selector(_setIconLoadingDelegate:)]) return;
    OrigamiIconLoader *loader = [OrigamiIconLoader new];
    objc_setAssociatedObject(web, &iconLoaderKey, loader, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [web _setIconLoadingDelegate:loader];
}

extern void origami_check_loading_icon(void *web, uint64_t generation);
void origami_schedule_icon_check(WKWebView *web, uint64_t generation) {
    __weak WKWebView *weakWeb = web;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        WKWebView *owner = weakWeb;
        if (owner.isLoading) origami_check_loading_icon((__bridge void *)owner, generation);
    });
}
