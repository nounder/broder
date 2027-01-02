// Hidden integration fixture deliberately compiles the runtime in this translation
// unit to prepare original local assets without adding an unpacked-install API.
#pragma clang diagnostic ignored "-Wnullability-completeness"
#pragma clang diagnostic ignored "-Wnonnull"
#import "../../src/extensions_runtime.m"
#import <objc/runtime.h>
#import "../../src/extension_diagnostics.h"
// WebKit offers navigator.mediaDevices only to an app that says why it wants
// the camera or microphone, as Origami's own Info.plist does. An executable
// outside a bundle reads its Info.plist from this section. Without a bundle
// identifier, WebKit keeps this program's data under its file name.
__attribute__((used, section("__TEXT,__info_plist"))) static const char InfoPlist[] =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict>"
    "<key>NSCameraUsageDescription</key><string>Runtime tests.</string>"
    "<key>NSMicrophoneUsageDescription</key><string>Runtime tests.</string>"
    "<key>NSAudioCaptureUsageDescription</key><string>Runtime tests.</string>"
    "</dict></plist>";
// Waits until `ready` says yes, which is the answer this returns. Asking it again
// after a yes could get a no, from sound just loud enough or a page just in time.
static BOOL Until(double seconds, BOOL (^ready)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:seconds];
    for (;;) {
        if (ready()) return YES;
        if (deadline.timeIntervalSinceNow<=0) return NO;
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    }
}
static id Eval(WKWebView *web,NSString *script) {
    if (!web) return nil;
    __block BOOL done=NO; __block id result;
    [web evaluateJavaScript:script completionHandler:^(id value,NSError *error) { result=value; done=YES; }];
    return Until(8,^BOOL{return done;}) ? result : nil;
}
static id AsyncEval(WKWebView *web,NSString *script) {
    if (!web) return nil;
    __block BOOL done=NO; __block id result;
    [web callAsyncJavaScript:script arguments:@{} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value,NSError *error) { result=value; done=YES; }];
    return Until(10,^BOOL{return done;}) ? result : nil;
}
static void Reply(void *token,void *result,void *code,void *message) {
    NSMutableDictionary *state=(__bridge NSMutableDictionary *)token;
    state[@"count"]=@([state[@"count"] integerValue]+1); state[@"result"]=(__bridge id)result ?: NSNull.null; state[@"error"]=(__bridge id)message ?: NSNull.null;
}
static NSMutableDictionary *Request(BREManager *manager,NSString *method,NSDictionary *params) {
    NSMutableDictionary *state=[@{@"count":@0} mutableCopy];
    origami_extensions_request((__bridge void *)manager,(__bridge void *)method,(__bridge void *)params,(__bridge void *)state,Reply);
    Until(15,^BOOL{return [state[@"count"] integerValue]>0;}); return state;
}
@interface FixtureWeb : WKWebView
@property(copy) NSURL *fixtureURL;
@end
@implementation FixtureWeb
- (NSURL *)URL { return self.fixtureURL; }
- (BOOL)isLoading { return NO; }
@end
static NSString *LastIdentifier; static int LastOperation=-1;
// Stands in for the browser opening a window: set while a test expects one.
static NSWindow *(^OpenWindow)(NSURL *);
// What the runtime had the browser tell the user, in place of a navigation.
static NSString *LastNotice;
// Stands in for what macOS says about recording sound: 0 yes, 1 no, 2 not asked yet.
static int Permission;
static int TestPermission(void) { return Permission; }
static void *Navigate(int operation,void *window,void *identifier,void *url) {
    LastOperation=operation; LastIdentifier=(__bridge NSString *)identifier;
    if (operation==8) { LastNotice=(__bridge NSString *)url; return NULL; }
    if (operation==7 && OpenWindow) return (__bridge void *)OpenWindow((__bridge NSURL *)url);
    return identifier ?: window;
}
static NSUInteger Changes;
static void Changed(void) { Changes++; }
static NSUInteger Checks,Failures;
static void Check(BOOL pass,NSString *name) { Checks++; if (!pass) { Failures++; fprintf(stderr,"FAIL %s\n",name.UTF8String); } else fprintf(stdout,"PASS %s\n",name.UTF8String); }
static NSArray *Snapshot(NSWindow *native,WKWebView *web,NSString *url,id selected,BOOL focused) {
    return @[@{@"id":@"window",@"native":native,@"selected":selected ?: NSNull.null,@"focused":@(focused),@"tabs":@[@{@"id":@"tab",@"web":web ?: (id)NSNull.null,@"url":url,@"title":@"Fixture"}]}];
}
// The window as the browser reports it while an internal page is selected in
// front of the website tab: a second tab with no page, address or title.
static NSArray *SnapshotBehindInternal(NSWindow *native,WKWebView *web,NSString *url) {
    return @[@{@"id":@"window",@"native":native,@"selected":@"internal",@"focused":@YES,@"tabs":@[@{@"id":@"tab",@"web":web ?: (id)NSNull.null,@"url":url,@"title":@"Fixture"},@{@"id":@"internal"}]}];
}
static BOOL Concealed(BREManager *manager,NSString *identifier) {
    BRETab *tab=manager.tabs[identifier];
    return tab && ![manager liveTab:tab] && ![tab webViewForWebExtensionContext:nil] && ![tab urlForWebExtensionContext:nil] && ![tab titleForWebExtensionContext:nil].length;
}
static void Sync(BREManager *manager,NSArray *snapshot) { origami_extensions_sync((__bridge void *)manager,(__bridge void *)snapshot); }
static NSMenuItem *FindMenuItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqual:title]) return item;
        NSMenuItem *nested=FindMenuItem(item.submenu,title); if (nested) return nested;
    }
    return nil;
}
static WKWebView *FindWebView(NSView *view) {
    if ([view isKindOfClass:WKWebView.class]) return (WKWebView *)view;
    for (NSView *child in view.subviews) { WKWebView *web=FindWebView(child); if (web) return web; }
    return nil;
}
@interface WKWebView (FixtureAudioSPI)
- (BOOL)_isPlayingAudio;
@end
static BOOL SimulatedPopupFocus;
// Stands in for the tap on WebKit's GPU process: a steady tone on each side,
// handed out at the pace of the Mac's audio clock, as a tab's sound is.
@interface TestTone : NSObject <BRECaptureSound>
@property BOOL stale;
// How many samples the tone has had to make by now.
@property (readonly) NSUInteger due;
@end
static NSUInteger TonesMade,TonesStopped; static double ToneRate,ToneDelay; static __weak TestTone *Tone;
// The seconds by which the Mac's audio clock is ahead of its ordinary one, as a page last read them, if one has.
// The two drift apart by up to a tenth of a second and back while other programs start and stop sound, as the
// other tests do when all run at once. A track plays on the audio clock, so a tone made on the ordinary one would
// run ahead of its track, or short of it, as no tab does.
static double ToneAhead=NAN;
// The sample from which the tone is quiet.
static NSUInteger ToneHushed=NSUIntegerMax;
// When the Mac last held sound up for about as long as the head start Origami gives it over what plays, a fifth of
// a second: a piece was long in coming, or the page had yet to take the pieces before it.
static NSTimeInterval ToneLate; static __weak BRECapture *ToneTaker;
@implementation TestTone {
    NSTimeInterval _made;
    NSTimeInterval _drained;
    double _ahead;
    NSUInteger _frames;
}
@synthesize rate=_rate;
- (instancetype)initWithProcess:(pid_t)process {
    if (ToneDelay) [NSThread sleepForTimeInterval:ToneDelay];
    if ((self=[super init])) { _rate=ToneRate; _made=_drained=NSProcessInfo.processInfo.systemUptime; _ahead=ToneAhead; TonesMade++; Tone=self; }
    return self;
}
- (NSUInteger)due {
    // The audio clock may first be read after the tone began.
    if (isnan(_ahead)) _ahead=ToneAhead;
    return MAX((NSProcessInfo.processInfo.systemUptime-_made+(isnan(_ahead) ? 0 : ToneAhead-_ahead))*_rate,(double)_frames);
}
- (NSData *)drain {
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    if (now-_drained+0.04*ToneTaker.unheard>=0.2 || ToneTaker.unheard>2) ToneLate=now;
    _drained=now;
    NSUInteger due=self.due;
    NSMutableData *sound=[NSMutableData dataWithLength:(due-_frames)*2*sizeof(float)]; float *samples=sound.mutableBytes;
    for (;_frames<due;_frames++) { double level=_frames<ToneHushed ? 0.25 : 0.05; *samples++=level*sin(2*M_PI*440*_frames/_rate); *samples++=level*sin(2*M_PI*1000*_frames/_rate); }
    return sound;
}
- (void)stop { TonesStopped++; }
@end
// Whether a page heard both tones at this level, each on its own side.
static BOOL Carries(NSDictionary *heard,double level) {
    NSArray *sides=[heard isKindOfClass:NSDictionary.class] ? heard[@"sides"] : nil;
    if (sides.count!=2) return NO;
    for (NSDictionary *side in sides) if (fabs([side[@"own"] doubleValue]-level)>level/5 || [side[@"other"] doubleValue]>level/25) return NO;
    return YES;
}
// The seconds by which the sound in a page's track is behind its source. The
// source turns quiet, and the page says since when it has heard that. This
// returns once the track is loud again.
static double Behind(WKWebView *page,double level,void (^turn)(BOOL)) {
    turn(YES); NSTimeInterval turned=NSDate.date.timeIntervalSince1970;
    __block NSDictionary *quiet;
    Until(1.5,^BOOL{ quiet=AsyncEval(page,[NSString stringWithFormat:@"return captureRegression.quiet(%f);",level*0.4]); return [quiet[@"seconds"] doubleValue]>0.02; });
    turn(NO);
    double behind=[quiet[@"at"] doubleValue]/1000-[quiet[@"seconds"] doubleValue]-turned;
    Until(MIN(MAX(behind,0),1.5)+0.1,^BOOL{return NO;});
    return behind;
}
// The real tap, counted: how much sound it has handed over.
@interface CountedTap : BRETap
@end
static NSUInteger TapFrames,TapDrains;
@implementation CountedTap
- (NSData *)drain { NSData *sound=[super drain]; TapFrames+=sound.length/(2*sizeof(float)); TapDrains++; return sound; }
@end
static NSString *Text(id value) { return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:value ?: @{} options:0 error:nil] encoding:NSUTF8StringEncoding]; }
static NSUInteger Jumps(NSDictionary *heard) { return [heard[@"sides"][0][@"jumps"] unsignedIntegerValue]+[heard[@"sides"][1][@"jumps"] unsignedIntegerValue]; }
@interface FixtureManager : BREManager @end
@implementation FixtureManager
- (BOOL)popupOwnsFocus { return SimulatedPopupFocus || [super popupOwnsFocus]; }
@end
// Model the native popover's shown state during a key-window handoff without
// opening a desktop window. Its contents remain the actual WebKit action view.
@interface FixtureShownPopover : NSPopover @end
@implementation FixtureShownPopover
- (BOOL)isShown { return YES; }
@end
static void TestDiagnostics(NSURL *profile) {
    NSURL *root=[profile URLByAppendingPathComponent:@"diagnostic-fixture" isDirectory:YES];
    BRExtensionDiagnostics *journal=[[BRExtensionDiagnostics alloc] initWithDirectoryURL:root];
    NSString *identifier=@"cccccccccccccccccccccccccccccccc";
    Check(![journal pathForExtension:@"../escaped"] && ![journal pathForExtension:@"https://example.test"],@"diagnostic paths reject arbitrary identifiers and traversal");
    [journal recordExtension:identifier event:@"fixture.error" message:@"https://example.test/path?token=query-secret#fragment Bearer bearer-secret password=password-secret person@example.test"];
    NSString *path=[journal pathForExtension:identifier];
    NSString *text=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSDictionary *line=[NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    Check([line[@"event"] isEqual:@"fixture.error"] && [text containsString:@"redacted"] && ![text containsString:@"query-secret"] && ![text containsString:@"bearer-secret"] && ![text containsString:@"password-secret"] && ![text containsString:@"person@example.test"],@"persistent diagnostic records redact query credentials bearer tokens and email");
    struct stat info; stat(path.fileSystemRepresentation,&info);
    Check((info.st_mode & 0777)==0600,@"diagnostic file has private permissions");
    NSString *worstCase=[[@"z" stringByPaddingToLength:8000 withString:@"z" startingAtIndex:0] stringByAppendingString:@"@invalid :// password=redact-this"];
    NSDate *scrubStart=NSDate.date;
    [journal recordExtension:identifier event:@"fixture.long-input" message:worstCase];
    Check(-scrubStart.timeIntervalSinceNow<3,@"bounded diagnostic scrub handles long malformed address and URL text promptly");
    NSMutableData *nearLimit=[NSMutableData dataWithLength:2*1024*1024-1];
    [nearLimit writeToFile:path atomically:NO];
    [journal recordExtension:identifier event:@"fixture.rotation" message:@"Record crosses the bounded journal threshold."];
    NSString *previous=[path stringByAppendingString:@".1"];
    struct stat current,old;
    Check(!stat(path.fileSystemRepresentation,&current) && !stat(previous.fileSystemRepresentation,&old) && current.st_size<=2*1024*1024 && old.st_size<=2*1024*1024,@"diagnostic rotation bounds current and previous journal files");
    NSString *linkedID=@"dddddddddddddddddddddddddddddddd";
    NSURL *linked=[root URLByAppendingPathComponent:[@"Logs/" stringByAppendingFormat:@"%@.jsonl",linkedID]];
    link(path.fileSystemRepresentation,linked.fileSystemRepresentation);
    Check(![journal pathForExtension:linkedID],@"diagnostic writer rejects hard-linked files");
    unlink(linked.fileSystemRepresentation);
    symlink(path.fileSystemRepresentation,linked.fileSystemRepresentation);
    Check(![journal pathForExtension:linkedID],@"diagnostic writer rejects symlink destinations");
    [journal close];
    journal=[[BRExtensionDiagnostics alloc] initWithDirectoryURL:root];
    Check([[journal pathForExtension:identifier] isEqual:path] && [NSFileManager.defaultManager fileExistsAtPath:previous],@"diagnostic history remains available after logger restart");
    NSURL *broken=[root URLByAppendingPathComponent:@"broken-worker" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:broken withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *manifest=@{@"manifest_version":@3,@"name":@"Original missing worker fixture",@"version":@"1",@"background":@{@"service_worker":@"missing-worker.js"}};
    [[NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil] writeToURL:[broken URLByAppendingPathComponent:@"manifest.json"] atomically:YES];
    __block BOOL parsed=NO; __block WKWebExtension *extension;
    [WKWebExtension extensionWithResourceBaseURL:broken completionHandler:^(WKWebExtension *value,NSError *error){extension=value;parsed=YES;}];
    Until(10,^BOOL{return parsed;});
    WKWebExtensionContext *context=extension ? [WKWebExtensionContext contextForExtension:extension] : nil;
    context.uniqueIdentifier=@"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee";
    [journal observeContext:context];
    WKWebExtensionControllerConfiguration *configuration=WKWebExtensionControllerConfiguration.nonPersistentConfiguration;
    configuration.defaultWebsiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    WKWebExtensionController *controller=[[WKWebExtensionController alloc] initWithConfiguration:configuration];
    NSError *loadError;
    if (context) [controller loadExtensionContext:context error:&loadError];
    // WebKit never calls this back for a missing worker, so wait for the record.
    [context loadBackgroundContentWithCompletionHandler:^(NSError *error){}];
    __block NSString *errorText;
    Until(10,^BOOL{errorText=[NSString stringWithContentsOfFile:[journal pathForExtension:context.uniqueIdentifier] encoding:NSUTF8StringEncoding error:nil];return context.errors.count>0 && [errorText containsString:@"runtime.error"];});
    Check(context.errors.count>0 && [errorText containsString:@"runtime.error"],@"actual WebKit missing-worker runtime error persists in extension diagnostics");
    if (context.loaded) [controller unloadExtensionContext:context error:nil];
    [journal forgetContext:context];
    [journal close];
}
static WKWebView *LifecycleView(BREEntry *entry) {
    if (!entry.context.loaded) return nil;
    WKWebView *web=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,400,300) configuration:entry.context.webViewConfiguration];
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"popup.html" relativeToURL:entry.context.baseURL]]];
    Until(10,^BOOL{return [Eval(web,@"typeof browser") isEqual:@"object"];});
    return web;
}
static BOOL SeedCookie(WKWebsiteDataStore *store, NSString *domain, NSString *name, NSString *value) {
    NSHTTPCookie *cookie=[NSHTTPCookie cookieWithProperties:@{NSHTTPCookieDomain:domain,NSHTTPCookiePath:@"/",NSHTTPCookieName:name,NSHTTPCookieValue:value,NSHTTPCookieSecure:@"TRUE",@"HttpOnly":@"TRUE"}];
    if (!cookie) return NO;
    __block BOOL done=NO;
    [store.httpCookieStore setCookie:cookie completionHandler:^{done=YES;}];
    return Until(5,^BOOL{return done;});
}
// An extension installed before Origami used Chromium's scheme has no scheme in
// its saved review. It keeps the address its stored data was written under.
static void TestSavedAddress(NSURL *profile, NSURL *fixture) { @autoreleasepool {
    NSString *identifier=@"cccccccccccccccccccccccccccccccc";
    NSURL *root=[profile URLByAppendingPathComponent:@"saved-address" isDirectory:YES];
    NSURL *extensions=[root URLByAppendingPathComponent:@"Extensions" isDirectory:YES];
    NSURL *packages=[extensions URLByAppendingPathComponent:@"Packages" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:packages withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager copyItemAtURL:fixture toURL:[packages URLByAppendingPathComponent:identifier isDirectory:YES] error:nil];
    NSDictionary *metadata=@{@"name":@"Original earlier install",@"permissions":@[@"storage",@"tabCapture"],@"origins":@[@"http://127.0.0.1/*"],@"warnings":@[@"The requested identity API is not supported by Origami.",@"Compatibility of the requested tabCapture API has not been verified in Origami.",@"Requested permissions unavailable in Origami: tabCapture",@"Original warning"]};
    NSDictionary *registry=@{@"version":@1,@"controller":NSUUID.UUID.UUIDString,@"items":@[@{@"id":identifier,@"enabled":@YES,@"metadata":metadata}]};
    NSURL *registryURL=[extensions URLByAppendingPathComponent:@"registry.json"];
    [[NSJSONSerialization dataWithJSONObject:registry options:0 error:nil] writeToURL:registryURL atomically:YES];
    void *handle=origami_extensions_create((__bridge void *)root,(__bridge void *)WKWebsiteDataStore.nonPersistentDataStore,NULL,Navigate);
    BREManager *manager=(__bridge BREManager *)handle; BREEntry *entry=manager.entries[identifier];
    Check(manager && Until(10,^BOOL{return entry.context.loaded;}) && [entry.context.baseURL.absoluteString isEqual:[NSString stringWithFormat:@"webkit-extension://%@/",identifier]],@"extension installed before the Chromium scheme keeps its WebKit address");
    Check([entry.metadata[@"warnings"] containsObject:@"Original warning"] && ![entry.metadata[@"warnings"] containsObject:@"The requested identity API is not supported by Origami."],@"saved review drops only the warnings about APIs Origami now answers");
    Check([entry.metadata[@"warnings"] containsObject:BRCaptureWarning] && ![[entry.metadata[@"warnings"] componentsJoinedByString:@"\n"] containsString:@"tabCapture"],@"an extension reviewed before Origami could record tabs is told what recording does to the other tabs, in place of being told it cannot");
    NSError *saveError=nil; [manager save:&saveError];
    NSDictionary *saved=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:registryURL] options:0 error:nil];
    Check(!saveError && !saved[@"items"][0][@"metadata"][@"scheme"],@"saving an earlier install does not move it to another address");
    Check([saved[@"items"][0][@"metadata"][@"granted"] isEqual:@[@"storage",@"tabCapture"]] && ![[manager snapshot][@"items"][0][@"newPermissions"] count],@"an install from before Origami asked again keeps what it had, and its registry now says what that was");
    origami_extensions_destroy(handle);
}}
// Origami learns APIs over time. One it could not give when the user reviewed
// an extension waits for the user, whether WebKit or Origami itself answers it.
static void TestNewPermissions(NSURL *profile, NSURL *fixture) { @autoreleasepool {
    NSString *identifier=@"hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh";
    NSURL *root=[profile URLByAppendingPathComponent:@"new-permissions" isDirectory:YES];
    NSURL *extensions=[root URLByAppendingPathComponent:@"Extensions" isDirectory:YES];
    NSURL *packages=[extensions URLByAppendingPathComponent:@"Packages" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:packages withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager copyItemAtURL:fixture toURL:[packages URLByAppendingPathComponent:identifier isDirectory:YES] error:nil];
    // The review was done by an Origami that could give storage and nothing else.
    NSDictionary *metadata=@{@"name":@"Reviewed by an earlier Origami",@"permissions":@[@"storage",@"cookies",@"idle",@"debugger"],@"granted":@[@"storage"],@"origins":@[@"http://127.0.0.1/*"],@"warnings":@[]};
    NSDictionary *registry=@{@"version":@1,@"controller":NSUUID.UUID.UUIDString,@"items":@[@{@"id":identifier,@"enabled":@YES,@"metadata":metadata}]};
    NSURL *registryURL=[extensions URLByAppendingPathComponent:@"registry.json"];
    [[NSJSONSerialization dataWithJSONObject:registry options:0 error:nil] writeToURL:registryURL atomically:YES];
    void *handle=origami_extensions_create((__bridge void *)root,(__bridge void *)WKWebsiteDataStore.nonPersistentDataStore,NULL,Navigate);
    BREManager *manager=(__bridge BREManager *)handle; BREEntry *entry=manager.entries[identifier];
    Check(manager && Until(10,^BOOL{return entry.context.loaded;}),@"an extension with permissions waiting still loads");
    NSDictionary *item=[Request(manager,@"extensions.get",@{})[@"result"][@"items"] firstObject];
    Check([item[@"newPermissions"] isEqual:@[@"cookies",@"idle"]],@"permissions Origami can give now but could not at the review are listed as waiting, and one it still cannot give is not");
    Check([entry.context hasPermission:@"storage"] && ![entry.context hasPermission:WKWebExtensionPermissionCookies],@"WebKit is not given a permission that waits");
    NSDictionary *query=@{@"method":@"idle.queryState",@"parameters":@{@"detectionIntervalInSeconds":@60}};
    __block NSError *refused=nil; __block id answer=nil; __block BOOL answered=NO;
    [manager answerCompat:query entry:entry reply:^(id result,NSError *error){ answer=result; refused=error; answered=YES; }];
    Check(Until(5,^BOOL{return answered;}) && [refused.localizedDescription containsString:@"not granted"],@"Origami does not answer an API whose permission waits");
    // The question is on the Extensions page. The toolbar says that there is one.
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,600,400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    BREToolbar *toolbar=CFBridgingRelease(origami_extensions_toolbar(handle,(__bridge void *)window));
    [window.contentView addSubview:toolbar]; toolbar.frame=NSMakeRect(0,0,200,40); [toolbar refresh];
    Check(!toolbar.more.hidden && toolbar.attention && !toolbar.attention.hidden && NSMaxX(toolbar.attention.frame)<=NSMaxX(toolbar.more.frame) && NSMinX(toolbar.attention.frame)>=NSMidX(toolbar.more.frame) && [toolbar.more.toolTip isEqual:@"Extensions: new permissions to review"] && toolbar.more.accessibilityHelp.length,@"the Extensions menu button is marked while permissions wait for an answer");
    Check(Request(manager,@"extensions.declinePermissions",@{@"id":@"iiiiiiiiiiiiiiiiiiiiiiiiiiiiiiii"})[@"error"]!=NSNull.null && Request(manager,@"extensions.declinePermissions",@{@"id":identifier,@"permissions":@[@"cookies"]})[@"error"]!=NSNull.null,@"keeping off needs an installed extension and takes no list from the page");
    NSDictionary *declined=Request(manager,@"extensions.declinePermissions",@{@"id":identifier});
    item=[declined[@"result"] isKindOfClass:NSDictionary.class] ? [declined[@"result"][@"items"] firstObject] : nil;
    Check(declined[@"error"]==NSNull.null && item && ![item[@"newPermissions"] count] && [item[@"declinedPermissions"] isEqual:@[@"cookies",@"idle"]] && !item[@"declined"] && ![entry.context hasPermission:WKWebExtensionPermissionCookies],@"keeping the permissions off answers the question and gives the extension nothing");
    Check(toolbar.attention.hidden && [toolbar.more.toolTip isEqual:@"Extensions"] && !toolbar.more.accessibilityHelp.length,@"the mark goes once the question is answered");
    Check(Request(manager,@"extensions.declinePermissions",@{@"id":identifier})[@"error"]!=NSNull.null,@"nothing waits to be kept off a second time");
    NSDictionary *kept=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:registryURL] options:0 error:nil];
    Check([[NSSet setWithArray:kept[@"items"][0][@"metadata"][@"declined"]] isEqual:[NSSet setWithArray:@[@"cookies",@"idle"]]] && [kept[@"items"][0][@"metadata"][@"granted"] isEqual:@[@"storage"]],@"the refusal is saved with the extension and grants nothing");
    answered=NO; refused=nil; answer=nil;
    [manager answerCompat:query entry:entry reply:^(id result,NSError *error){ answer=result; refused=error; answered=YES; }];
    Check(Until(5,^BOOL{return answered;}) && [refused.localizedDescription containsString:@"not granted"],@"Origami still does not answer an API whose permission the user kept off");
    [toolbar removeFromSuperview];
    Check(Request(manager,@"extensions.allowPermissions",@{@"id":@"iiiiiiiiiiiiiiiiiiiiiiiiiiiiiiii"})[@"error"]!=NSNull.null && Request(manager,@"extensions.allowPermissions",@{@"id":identifier,@"permissions":@[@"debugger"]})[@"error"]!=NSNull.null,@"allowing needs an installed extension and takes no list from the page");
    NSDictionary *allowed=Request(manager,@"extensions.allowPermissions",@{@"id":identifier});
    item=[allowed[@"result"] isKindOfClass:NSDictionary.class] ? [allowed[@"result"][@"items"] firstObject] : nil;
    Check(allowed[@"error"]==NSNull.null && item && ![item[@"newPermissions"] count] && ![item[@"declinedPermissions"] count] && [entry.context hasPermission:WKWebExtensionPermissionCookies] && ![entry.context hasPermission:@"debugger"],@"permissions kept off can still be allowed: the loaded extension gets them and nothing else");
    answered=NO; refused=nil; answer=nil;
    [manager answerCompat:query entry:entry reply:^(id result,NSError *error){ answer=result; refused=error; answered=YES; }];
    Check(Until(5,^BOOL{return answered;}) && !refused && answer,@"Origami answers the API once its permission is allowed");
    Check(Request(manager,@"extensions.allowPermissions",@{@"id":identifier})[@"error"]!=NSNull.null,@"nothing is left to allow a second time");
    NSDictionary *saved=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:registryURL] options:0 error:nil];
    Check([[NSSet setWithArray:saved[@"items"][0][@"metadata"][@"granted"]] isEqual:[NSSet setWithArray:@[@"storage",@"cookies",@"idle"]]] && !saved[@"items"][0][@"metadata"][@"declined"],@"the answer is saved with the extension, and the earlier refusal is gone");
    origami_extensions_destroy(handle);
}}
static void TestHostGrantRestoration(NSURL *profile, NSURL *fixture) {
    NSString *identifier=@"dddddddddddddddddddddddddddddddd";
    NSArray *invalidGrants=@[@[@"http://127.0.0.1/*",@"https://user@bad.test/*"],@[@"file:///*"],@[@"<all_urls>"],@[@"https://not-requested.test/*"]];
    for (NSUInteger index=0; index<invalidGrants.count; index++) { @autoreleasepool {
        NSURL *root=[profile URLByAppendingPathComponent:[NSString stringWithFormat:@"pattern-restore-%lu",(unsigned long)index] isDirectory:YES];
        NSURL *extensions=[root URLByAppendingPathComponent:@"Extensions" isDirectory:YES];
        NSURL *packages=[extensions URLByAppendingPathComponent:@"Packages" isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:packages withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *installed=[packages URLByAppendingPathComponent:identifier isDirectory:YES];
        [NSFileManager.defaultManager copyItemAtURL:fixture toURL:installed error:nil];
        NSDictionary *metadata=@{@"name":@"Original invalid grants fixture",@"permissions":@[],@"origins":invalidGrants[index],@"warnings":@[]};
        NSDictionary *record=@{@"id":identifier,@"enabled":@YES,@"metadata":metadata};
        NSDictionary *registry=@{@"version":@1,@"controller":NSUUID.UUID.UUIDString,@"items":@[record]};
        [[NSJSONSerialization dataWithJSONObject:registry options:0 error:nil] writeToURL:[extensions URLByAppendingPathComponent:@"registry.json"] atomically:YES];
        WKWebsiteDataStore *store=WKWebsiteDataStore.nonPersistentDataStore;
        void *handle=origami_extensions_create((__bridge void *)root,(__bridge void *)store,NULL,Navigate);
        BREManager *manager=(__bridge BREManager *)handle;
        Check(manager && Until(10,^BOOL{return manager.entries[identifier].failure.length>0;}) && !manager.entries[identifier].context && !manager.controller.extensionContexts.count && [NSFileManager.defaultManager fileExistsAtPath:installed.path],@"invalid, excluded or undeclared saved patterns refuse the entire context and preserve the package");
        NSString *log=[NSString stringWithContentsOfFile:[manager.diagnostics pathForExtension:identifier] encoding:NSUTF8StringEncoding error:nil];
        Check([log containsString:@"permissions.invalid"],@"saved pattern failure is explicit in extension diagnostics");
        // The same invalid grant must also fail before a review token is issued.
        NSURL *candidate=[manager.staging URLByAppendingPathComponent:@"invalid-review" isDirectory:YES];
        [NSFileManager.defaultManager copyItemAtURL:fixture toURL:candidate error:nil];
        __block BOOL completed=NO; __block NSError *failure=nil;
        [manager acceptDirectory:candidate identifier:@"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" metadata:@{@"permissions":@[],@"grantableHostPermissions":invalidGrants[index],@"warnings":@[]} completion:^(NSError *error){failure=error;completed=YES;}];
        Check(Until(10,^BOOL{return completed;}) && failure && !manager.pending && ![NSFileManager.defaultManager fileExistsAtPath:candidate.path],@"preparation rejects the same invalid grants without publishing a partial review");
        origami_extensions_destroy(handle);
    }}
}
static void TestCookies(BREManager *manager, BREEntry *entry, WKWebView *view, WKWebsiteDataStore *store) {
    WKWebsiteDataStore *privateStore=WKWebsiteDataStore.nonPersistentDataStore;
    Check(SeedCookie(store,@"cookies.example.test",@"native-cookie",@"regular-sentinel") && SeedCookie(store,@"blocked.example.test",@"blocked-cookie",@"blocked-sentinel") && SeedCookie(privateStore,@"cookies.example.test",@"native-cookie",@"private-sentinel") && SeedCookie(privateStore,@"cookies.example.test",@"private-only-cookie",@"private-only-sentinel"),@"cookie regression seeds only disposable regular and private stores");
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,300) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; window.releasedWhenClosed=NO;
    WKWebViewConfiguration *configuration=[WKWebViewConfiguration new]; configuration.websiteDataStore=privateStore;
    WKWebView *privateWeb=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,400,300) configuration:configuration]; window.contentView=privateWeb;
    Sync(manager,Snapshot(window,privateWeb,@"https://cookies.example.test/",@"tab",YES));
    Check(Concealed(manager,@"tab") && !entry.context.hasAccessToPrivateData,@"cookie permission does not expose a private tab or grant private data access");
    WKWebViewConfiguration *regularConfiguration=[WKWebViewConfiguration new]; regularConfiguration.websiteDataStore=store; regularConfiguration.webExtensionController=manager.controller;
    FixtureWeb *regularWeb=[[FixtureWeb alloc] initWithFrame:privateWeb.frame configuration:regularConfiguration]; regularWeb.fixtureURL=[NSURL URLWithString:@"https://cookies.example.test/"];
    Sync(manager,Snapshot(window,regularWeb,regularWeb.URL.absoluteString,@"tab",YES));
    NSDictionary *result=AsyncEval(view,@"return await browser.runtime.sendMessage('regression-cookies');");
    Check([entry.context hasPermission:WKWebExtensionPermissionCookies] && [result[@"available"] boolValue],@"reviewed cookies permission exposes the native API in the worker");
    Check([AsyncEval(view,@"const cookie=await browser.cookies.get({url:'https://cookies.example.test/',name:'native-cookie'});return cookie?.value==='regular-sentinel';") boolValue],@"extension page cookie reads use the same permitted regular store as the worker");
    Check([result[@"nativeRead"] boolValue] && [result[@"callbackRead"] boolValue],@"worker promise and callback cookie reads use the regular store including Secure and HttpOnly cookies");
    Check([result[@"crud"] boolValue],@"worker cookie set get getAll and remove round trip");
    Check([result[@"blockedRead"] boolValue] && [result[@"blockedWrite"] boolValue] && [result[@"blockedRemove"] boolValue] && [result[@"filtered"] boolValue],@"cookie operations and enumeration enforce reviewed website permissions");
    Check([result[@"privateHidden"] boolValue] && [result[@"invalidStoreDenied"] boolValue],@"private cookie values and stores remain inaccessible even for a permitted website");
    if (!result || [[result allValues] containsObject:@NO]) fprintf(stderr,"cookie regression flags: %s\n",result.description.UTF8String);
    Sync(manager,@[]); window.contentView=[NSView new]; [window close];
}
// WebKit treats loads in a persistent controller's first seconds as restoration,
// and a user-reviewed install comes after that. So this makes the controller and
// returns the rest of the test, to run after the other tests have used the time.
static void (^StartPersistentLifecycle(NSURL *profile, NSURL *fixture))(void) {
    NSUUID *storeIdentifier=NSUUID.UUID;
    void (^finish)(void);
    @autoreleasepool {
        __block WKWebsiteDataStore *store=[WKWebsiteDataStore dataStoreForIdentifier:storeIdentifier];
        NSURL *directory=[profile URLByAppendingPathComponent:@"persistent-lifecycle" isDirectory:YES];
        __block void *handle=origami_extensions_create((__bridge void *)directory,(__bridge void *)store,NULL,Navigate);
        __block BREManager *manager=(__bridge BREManager *)handle;
        NSTimeInterval started=NSProcessInfo.processInfo.systemUptime;
        NSDictionary *ownedStores=@{@"controller":manager.storageID.UUIDString,@"website":storeIdentifier.UUIDString};
        [[NSJSONSerialization dataWithJSONObject:ownedStores options:0 error:nil] writeToURL:[profile URLByAppendingPathComponent:@"lifecycle-cleanup.json"] atomically:YES];
        Check(manager.controller.configuration.persistent && store.persistent,@"lifecycle regression uses unique persistent controller and website store");
        NSString *identifier=@"ffffffffffffffffffffffffffffffff";
        NSURL *candidate=[manager.staging URLByAppendingPathComponent:@"lifecycle-fixture" isDirectory:YES];
        [NSFileManager.defaultManager copyItemAtURL:fixture toURL:candidate error:nil];
        __block BOOL prepared=NO; __block NSError *error;
        [manager acceptDirectory:candidate identifier:identifier metadata:@{@"permissions":@[@"storage",@"tabs",@"activeTab",@"cookies",@"contextMenus",@"sidePanel",@"declarativeNetRequest"],@"grantableHostPermissions":@[@"http://127.0.0.1/*",@"https://cookies.example.test/*"],@"warnings":@[]} completion:^(NSError *failure){error=failure;prepared=YES;}];
        finish=[^{
    @autoreleasepool {
        NSTimeInterval warmup=6-(NSProcessInfo.processInfo.systemUptime-started);
        if (warmup>0) Until(warmup,^BOOL{return NO;});
        Until(15,^BOOL{return prepared;});
        Check(!error && Request(manager,@"extensions.install",@{@"token":manager.pending[@"token"] ?: @""})[@"error"]==NSNull.null,@"persistent lifecycle fixture installs through review path");
        __block NSDictionary *state;
        @autoreleasepool {
        WKWebView *view=LifecycleView(manager.entries[identifier]);
        Check(Until(8,^BOOL{state=AsyncEval(view,@"return await browser.runtime.sendMessage('regression-lifecycle');");return [state[@"installCount"] intValue]==1;}) && [state[@"installReasons"] isEqual:@[@"install"]],@"first installation emits exactly one real runtime.onInstalled install event");
        if ([state[@"installCount"] intValue]!=1) fprintf(stderr,"initial lifecycle state: %s\n",state.description.UTF8String);
        TestCookies(manager,manager.entries[identifier],view,store);
        AsyncEval(view,@"await browser.storage.local.set({lifecycleSentinel:'preserve-on-enable-and-restart'}); return true;");
        WKWebExtensionContext *quotaContext=manager.entries[identifier].context;
        Check(![quotaContext hasPermission:WKWebExtensionPermissionUnlimitedStorage],@"storage permission alone keeps the native quota");
        Check(Request(manager,@"extensions.setStorageQuotaUnlimited",@{@"id":identifier,@"enabled":@YES})[@"error"]!=NSNull.null && ![quotaContext hasPermission:WKWebExtensionPermissionUnlimitedStorage],@"retired quota endpoint cannot grant unlimited storage");
        NSDictionary *bounded=AsyncEval(view,@"try { await browser.storage.local.set({quotaTooLarge:'x'.repeat(browser.storage.local.QUOTA_BYTES+1)}); return {rejected:false}; } catch(e) {const data=await browser.storage.local.get(['quotaTooLarge','lifecycleSentinel']);return {rejected:true,absent:!('quotaTooLarge' in data),sentinel:data.lifecycleSentinel};}");
        Check([bounded[@"rejected"] boolValue] && [bounded[@"absent"] boolValue] && [bounded[@"sentinel"] isEqual:@"preserve-on-enable-and-restart"],@"native quota rejects oversized writes without changing existing stored values");
        // Emulate the retired release's grant before migrating its registry.
        [quotaContext setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedExplicitly forPermission:WKWebExtensionPermissionUnlimitedStorage];
        Check([quotaContext hasPermission:WKWebExtensionPermissionUnlimitedStorage],@"migration fixture begins with the legacy permission grant");
        [view stopLoading]; view=nil;
        }
        NSDictionary *disabled=Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@NO});
        NSDictionary *enabled=Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@YES});
        NSDictionary *pending=[Request(manager,@"extensions.get",@{})[@"result"][@"items"] firstObject];
        Check(disabled[@"error"]==NSNull.null && enabled[@"error"]==NSNull.null && [pending[@"restartRequired"] boolValue] && ![pending[@"active"] boolValue] && !manager.entries[identifier].context.loaded && manager.controller.extensionContexts.count==0,@"re-enable stays unloaded until restart so WebKit cannot redispatch installation");
        NSDictionary *cancelled=Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@NO});
        pending=[Request(manager,@"extensions.get",@{})[@"result"][@"items"] firstObject];
        Check(cancelled[@"error"]==NSNull.null && ![pending[@"restartRequired"] boolValue] && !manager.entries[identifier].enabled && !manager.entries[identifier].context.loaded,@"disabling a pending re-enable cancels restart activation without loading code");
        Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@YES});
        manager.controllerCreatedAt=NSProcessInfo.processInfo.systemUptime-5;
        manager.entries[identifier].restartRequired=NO;
        manager.entries[identifier].failure=@"";
        __block BOOL expiredFinished=NO; __block NSError *expiredError;
        [manager loadEntry:manager.entries[identifier] startupResume:YES completion:^(NSError *failure){expiredError=failure;expiredFinished=YES;}];
        Check(Until(15,^BOOL{return expiredFinished;}) && expiredError && manager.entries[identifier].restartRequired && manager.entries[identifier].failure.length && !manager.entries[identifier].context.loaded && manager.controller.extensionContexts.count==0,@"expired startup restoration refuses to load code and requires restart before another install event");
        NSURL *registryURL=[manager.directory URLByAppendingPathComponent:@"registry.json"];
        origami_extensions_destroy(handle); manager=nil;
        NSMutableDictionary *legacy=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:registryURL] options:NSJSONReadingMutableContainers error:nil];
        legacy[@"items"][0][@"storageQuotaUnlimited"]=@YES;
        [[NSJSONSerialization dataWithJSONObject:legacy options:0 error:nil] writeToURL:registryURL atomically:YES];
        handle=origami_extensions_create((__bridge void *)directory,(__bridge void *)store,NULL,Navigate); manager=(__bridge BREManager *)handle;
        Until(15,^BOOL{return manager.entries[identifier].context.loaded;});
        @autoreleasepool {
        WKWebView *view=LifecycleView(manager.entries[identifier]);
        Until(.25,^BOOL{return NO;});
        NSDictionary *migrated=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:registryURL] options:0 error:nil];
        Check(manager.entries[identifier].context.loaded && ![manager.entries[identifier].context hasPermission:WKWebExtensionPermissionUnlimitedStorage] && !migrated[@"items"][0][@"storageQuotaUnlimited"],@"migration removes the legacy quota override and revokes its grant without removing the extension");
        state=AsyncEval(view,@"return await browser.runtime.sendMessage('regression-lifecycle');");
        Check([state[@"installCount"] intValue]==1 && [state[@"installReasons"] isEqual:@[@"install"]] && [state[@"lifecycleSentinel"] isEqual:@"preserve-on-enable-and-restart"],@"fresh controller preserves storage and install count after deferred enable and refused expired restoration");
        [view stopLoading]; view=nil;
        }
        NSDictionary *cleanup=Request(manager,@"extensions.remove",@{@"id":identifier});
        if (cleanup[@"error"]!=NSNull.null) fprintf(stderr,"lifecycle extension cleanup: %s\n",[cleanup[@"error"] description].UTF8String);
        Check(cleanup[@"error"]==NSNull.null,@"persistent lifecycle fixture removes extension data before cleanup");
        origami_extensions_destroy(handle); manager=nil; store=nil;
    }
    // The store can stay in use for a moment after its controller is gone.
    __block BOOL removed=NO, removing=NO; __block NSError *removalError;
    Check(Until(15,^BOOL{
        if (!removed && !removing) {
            removing=YES;
            [WKWebsiteDataStore removeDataStoreForIdentifier:storeIdentifier completionHandler:^(NSError *failure){removalError=failure;removing=NO;removed=!failure;}];
        }
        return removed;
    }),@"unique persistent lifecycle website store is removed after regression");
    if (removalError) fprintf(stderr,"lifecycle store cleanup %s: %s\n",storeIdentifier.UUIDString.UTF8String,removalError.description.UTF8String);
        } copy];
    }
    return finish;
}
int main(int argc,const char *argv[]) { @autoreleasepool {
    setvbuf(stdout,NULL,_IOLBF,0);
    if (argc!=4) return 2;
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    // No App Nap or timer coalescing: the capture checks measure time.
    id activity=[NSProcessInfo.processInfo beginActivityWithOptions:(NSActivityUserInitiatedAllowingIdleSystemSleep|NSActivityLatencyCritical) reason:@"Running extension runtime tests."];
    (void)activity;
    NSURL *profile=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
    NSURL *fixture=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]] isDirectory:YES];
    void (^finishLifecycle)(void)=StartPersistentLifecycle(profile,fixture);
    NSString *page=[NSString stringWithUTF8String:argv[3]];
    WKWebsiteDataStore *store=WKWebsiteDataStore.nonPersistentDataStore;
    void *handle=origami_extensions_create((__bridge void *)profile,(__bridge void *)store,NULL,Navigate);
    BREManager *manager=(__bridge BREManager *)handle;
    Check(manager && manager.controller && !manager.controller.configuration.persistent,@"isolated runtime creates with nonpersistent fixture store");
    if (!manager) return 1;
    object_setClass(manager,FixtureManager.class);
    Check([Request(manager,@"extensions.get",@{})[@"result"][@"items"] count]==0,@"empty registry");
    Check(Request(manager,@"extensions.prepare",@{@"source":@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"})[@"error"]!=NSNull.null,@"no privileged page prepare operation");
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,640,480) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; window.releasedWhenClosed=NO;
    WKWebViewConfiguration *configuration=[WKWebViewConfiguration new]; configuration.websiteDataStore=store; configuration.webExtensionController=manager.controller;
    WKWebView *web=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,640,480) configuration:configuration]; window.contentView=web;
    Sync(manager,Snapshot(window,nil,@"",@"tab",YES)); BRETab *stable=manager.tabs[@"tab"];
    __block NSError *operationError;
    [stable activateForWebExtensionContext:nil completionHandler:^(NSError *error){operationError=error;}];
    Check(!operationError && LastOperation==2 && [LastIdentifier isEqual:@"tab"],@"blank tab callback uses stable identity");
    [stable loadURL:[NSURL URLWithString:@"file:///secret"] forWebExtensionContext:nil completionHandler:^(NSError *error){operationError=error;}]; Check(operationError!=nil,@"file navigation rejected by adapter");
    Sync(manager,Snapshot(window,web,page,@"tab",YES)); Check(manager.tabs[@"tab"]==stable,@"allocated view preserves adapter identity");
    Sync(manager,Snapshot(window,web,@"origami://settings/",@"tab",YES)); Check(Concealed(manager,@"tab") && manager.tabs[@"tab"]==stable,@"internal URL in a malformed root snapshot leaves a tab without page, address or title");
    WKWebViewConfiguration *privateConfiguration=[WKWebViewConfiguration new]; privateConfiguration.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    WKWebView *privateWeb=[[WKWebView alloc] initWithFrame:web.frame configuration:privateConfiguration];
    Sync(manager,Snapshot(window,privateWeb,page,@"tab",YES)); Check(Concealed(manager,@"tab"),@"controller-free private view is never handed to an extension");
    Sync(manager,SnapshotBehindInternal(window,web,page)); BREWindow *adapter=manager.orderedWindows.firstObject;
    // WebKit drops every tab of a window whose active tab is not among its tabs.
    Check(adapter.tabs.count==2 && [adapter.tabs containsObject:adapter.active] && Concealed(manager,@"internal") && [manager liveTab:manager.tabs[@"tab"]],@"internal selected tab stays in the window's tab list as an empty tab");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    BREToolbar *toolbar=CFBridgingRelease(origami_extensions_toolbar(handle,(__bridge void *)window));
    [window.contentView addSubview:toolbar];
    Check([toolbar desiredWidth]==0 && !toolbar.canInstall && toolbar.glass.hidden && toolbar.more.hidden,@"a toolbar with no actions and nothing to install shows nothing");
    NSGlassEffectView *glass=toolbar.glass;
    Check(glass && glass.cornerRadius==15 && glass.effectIsInteractive && NSHeight(glass.frame)==30 && NSMinY(glass.frame)==5 && !toolbar.more.bordered,@"shared glass matches the tab's 30-point height and five-point top inset");
    FixtureWeb *storeWeb=[[FixtureWeb alloc] initWithFrame:web.frame configuration:configuration];
    NSString *storeURL=@"https://chromewebstore.google.com/detail/fixture/abcdefghijklmnopabcdefghijklmnop";
    storeWeb.fixtureURL=[NSURL URLWithString:storeURL]; Sync(manager,Snapshot(window,storeWeb,storeURL,@"tab",YES));
    toolbar.frame=NSMakeRect(0,0,[toolbar desiredWidth],40);
    Check(toolbar.canInstall && [toolbar desiredWidth]==160,@"trusted committed CWS listing exposes native Add to Origami");
    Check(toolbar.add.superview==glass.contentView && toolbar.more.superview==glass.contentView && NSMidY(toolbar.add.frame)==NSMidY(toolbar.more.frame) && NSMaxX(toolbar.add.frame)<NSMinX(toolbar.more.frame) && NSWidth(glass.frame)==154,@"store install and management buttons share one fitted capsule without overlap");
    NSString *searchURL=@"https://chromewebstore.google.com/search/mymind";
    storeWeb.fixtureURL=[NSURL URLWithString:searchURL]; Sync(manager,Snapshot(window,storeWeb,searchURL,@"tab",YES)); [toolbar refresh];
    Check(!toolbar.canInstall && toolbar.add.hidden,@"CWS search page does not offer installation without an extension identity");
    NSString *mymindURL=@"https://chromewebstore.google.com/detail/mymind-%E2%80%94-an-extension-for/nmgcefdhjpjefhgcpocffdlibknajbmj?hl=en-US";
    storeWeb.fixtureURL=[NSURL URLWithString:mymindURL]; Sync(manager,Snapshot(window,storeWeb,mymindURL,@"tab",YES)); [toolbar refresh];
    Check(toolbar.canInstall && !toolbar.add.hidden && toolbar.add.enabled && [toolbar desiredWidth]==160,@"search to Unicode mymind listing reveals enabled native Add to Origami and reserves toolbar width");
    storeWeb.fixtureURL=[NSURL URLWithString:searchURL]; Sync(manager,Snapshot(window,storeWeb,searchURL,@"tab",YES)); [toolbar refresh];
    Check(!toolbar.canInstall && toolbar.add.hidden && toolbar.more.hidden && glass.hidden && [toolbar desiredWidth]==0,@"returning from listing to CWS search hides the install action and the empty toolbar");
    storeWeb.fixtureURL=[NSURL URLWithString:@"https://chromewebstore.google.com.evil.test/detail/fixture/abcdefghijklmnopabcdefghijklmnop"];
    Check(!toolbar.canInstall,@"lookalike store origin cannot expose install control");
    storeWeb.fixtureURL=[NSURL URLWithString:@"https://chromewebstore.google.com/detail/fixture/abcdefghijklmnopabcdefghijklmnop#bad"];
    Check(!toolbar.canInstall,@"malformed store listing cannot expose install control");
    // An install always happens with the Extensions page selected.
    Sync(manager,SnapshotBehindInternal(window,web,page));
    NSURL *candidate=[manager.staging URLByAppendingPathComponent:@"original-fixture" isDirectory:YES]; __block NSError *error;
    [NSFileManager.defaultManager copyItemAtURL:fixture toURL:candidate error:&error];
    __block BOOL prepared=NO;
    NSString *identifier=@"abcdefghijklmnopabcdefghijklmnop";
    [manager acceptDirectory:candidate identifier:identifier metadata:@{@"permissions":@[@"storage",@"tabs",@"activeTab",@"contextMenus",@"sidePanel",@"declarativeNetRequest",@"identity",@"offscreen",@"idle",@"system.display",@"notifications",@"tabCapture"],@"grantableHostPermissions":@[@"http://127.0.0.1/*"],@"warnings":@[]} completion:^(NSError *failure){ error=failure; prepared=YES; }];
    Check(Until(15,^BOOL{return prepared;}) && !error && manager.pending && manager.controller.extensionContexts.count==0,@"prepare parses without loading or granting code");
    Check([manager.pending[@"warnings"] containsObject:BRCaptureWarning],@"the review of an extension that may record tabs says what recording does to the other tabs");
    NSString *token=manager.pending[@"token"];
    Check(Request(manager,@"extensions.install",@{@"token":@"wrong"})[@"error"]!=NSNull.null,@"stale review token rejected");
    NSDictionary *installed=Request(manager,@"extensions.install",@{@"token":token ?: @""});
    if (installed[@"error"]!=NSNull.null) fprintf(stderr,"install: %s\n",[installed[@"error"] description].UTF8String);
    BREEntry *entry=manager.entries[identifier];
    Check(installed[@"error"]==NSNull.null && [installed[@"count"] intValue]==1 && entry.context.loaded && entry.enabled && !manager.pending,@"review token installs exactly once");
    if (!entry.context.loaded) { origami_extensions_destroy(handle); return 1; }
    Check([entry.context.baseURL.absoluteString isEqual:[NSString stringWithFormat:@"chrome-extension://%@/",identifier]] && [entry.metadata[@"scheme"] isEqual:@"chrome-extension"],@"new installation is served from Chromium's extension address");
    NSURL *installedPackage=[manager.packages URLByAppendingPathComponent:identifier isDirectory:YES];
    NSString *loader=[NSString stringWithContentsOfURL:[installedPackage URLByAppendingPathComponent:@"background.js"] encoding:NSUTF8StringEncoding error:nil];
    NSArray *compatFiles=[NSFileManager.defaultManager contentsOfDirectoryAtPath:[installedPackage URLByAppendingPathComponent:@"_origami"].path error:nil];
    Check([loader hasPrefix:BRCompatLoaderMark] && [loader containsString:@"importScripts(\"/_origami/compat-"] && [loader containsString:@"\"/background.origami-original.js\""] && compatFiles.count==1 && [[NSString stringWithContentsOfURL:[installedPackage URLByAppendingPathComponent:@"background.origami-original.js"] encoding:NSUTF8StringEncoding error:nil] containsString:@"compatRegressionMessage"],@"installed worker loads the compatibility script and then the extension's own script");
    [@"stale" writeToURL:[installedPackage URLByAppendingPathComponent:@"_origami/compat-0000000000000000.js"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSError *repeatError=nil;
    Check(BRInstallCompat(installedPackage,&repeatError) && [[NSString stringWithContentsOfURL:[installedPackage URLByAppendingPathComponent:@"background.js"] encoding:NSUTF8StringEncoding error:nil] isEqual:loader] && [[NSFileManager.defaultManager contentsOfDirectoryAtPath:[installedPackage URLByAppendingPathComponent:@"_origami"].path error:nil] isEqual:compatFiles],@"preparing an installed package again keeps one loader and removes an outdated script");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    NSURL *registryURL=[manager.directory URLByAppendingPathComponent:@"registry.json"];
    NSData *savedRegistry=[NSData dataWithContentsOfURL:registryURL]; NSDictionary *originalMetadata=[entry.metadata copy];
    entry.metadata[@"description"]=[@"x" stringByPaddingToLength:8*1024*1024 withString:@"x" startingAtIndex:0];
    NSError *capacityError=nil;
    Check(![manager save:&capacityError] && capacityError && [[NSData dataWithContentsOfURL:registryURL] isEqual:savedRegistry],@"oversized registry rejected without replacing enabled persisted state");
    entry.metadata=[originalMetadata mutableCopy];
    NSMutableDictionary *originalEntries=[manager.entries mutableCopy];
    for (NSUInteger index=0;index<101;index++) manager.entries[[NSString stringWithFormat:@"capacity-%lu",(unsigned long)index]]=entry;
    capacityError=nil;
    Check(![manager save:&capacityError] && capacityError && [[NSData dataWithContentsOfURL:registryURL] isEqual:savedRegistry],@"registry entry limit matches reader and leaves persisted state intact");
    manager.entries=originalEntries;
    Check(!entry.context.hasAccessToPrivateData && entry.context.grantedPermissionMatchPatterns.count==1,@"only reviewed HTTP grant and no private grant");
    Check(![entry.context hasAccessToURL:[NSURL URLWithString:@"file:///secret"]] && ![entry.context hasAccessToURL:[NSURL URLWithString:@"origami://settings/"]],@"file and internal origins denied");
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:page]]];
    Check(Until(15,^BOOL{return !web.loading && web.URL!=nil;}),@"regular fixture navigation completes");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    __block NSString *probe;
    Check(Until(15,^BOOL{ probe=Eval(web,@"document.documentElement.dataset.extensionResult");return [probe isKindOfClass:NSString.class] && probe.length>0;}),@"installed content script communicates with background worker");
    NSDictionary *response=probe ? [NSJSONSerialization JSONObjectWithData:[probe dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    if (![response[@"storage"] isEqual:@"stored-by-worker"] || ![response[@"internalNavigationDenied"] boolValue] || [response[@"tabs"] count]!=1) fprintf(stderr,"worker response: %s (raw %s)\n",response.description.UTF8String,probe.UTF8String);
    Check([response[@"storage"] isEqual:@"stored-by-worker"] && [response[@"internalNavigationDenied"] boolValue] && [response[@"tabs"] count]==1,@"worker storage and regular-only tabs API, from a tab that was behind an internal page at install");
    NSURL *extensionFrameURL=[NSURL URLWithString:@"popup.html" relativeToURL:entry.context.baseURL].absoluteURL;
    Check(origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)extensionFrameURL),@"loaded extension resource iframe allowed on reviewed regular website");
    Check(!origami_extensions_allows_subframe(handle,(__bridge void *)privateWeb,(__bridge void *)extensionFrameURL) && !origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)[NSURL URLWithString:@"file:///secret"]),@"extension iframe policy rejects private views and file schemes");
    Check(!origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)[NSURL URLWithString:@"webkit-extension://not-installed/popup.html"]) && !origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)[NSURL URLWithString:[extensionFrameURL.absoluteString stringByReplacingOccurrencesOfString:@"://" withString:@"://user@"]]),@"extension iframe policy rejects unknown identities and URL credentials");
    [entry.context setPermissionStatus:WKWebExtensionContextPermissionStatusDeniedExplicitly forURL:web.URL];
    Check(!origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)extensionFrameURL),@"extension iframe policy requires the current top-level website grant");
    [entry.context setPermissionStatus:WKWebExtensionContextPermissionStatusUnknown forURL:web.URL];
    Sync(manager,Snapshot(window,web,@"origami://settings/",@"tab",YES));
    Check(!origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)extensionFrameURL),@"extension iframe policy rejects internal selection even while old website remains allocated");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    toolbar.frame=NSMakeRect(0,0,[toolbar desiredWidth],40);
    [toolbar refresh]; Check(toolbar.buttons[identifier] && [toolbar desiredWidth]==70,@"installed action has native toolbar button");
    BREActionButton *actionButton=(BREActionButton *)toolbar.buttons[identifier];
    Check(toolbar.subviews.count==1 && actionButton.superview==glass.contentView && toolbar.more.superview==glass.contentView && NSEqualSizes(glass.frame.size,NSMakeSize(64,30)) && NSMidY(glass.frame)==20 && MAX(actionButton.image.size.width,actionButton.image.size.height)==20 && !actionButton.bordered,@"extension and management icons share exactly one tab-height glass capsule");
    NSPoint actionCenter=[actionButton convertPoint:NSMakePoint(NSMidX(actionButton.bounds),NSMidY(actionButton.bounds)) toView:toolbar];
    [toolbar layoutSubtreeIfNeeded];
    Check([toolbar hitTest:actionCenter]==actionButton,@"glass content preserves the extension button hit target and popup anchor");
    NSPoint menuCenter=[toolbar.more convertPoint:NSMakePoint(NSMidX(toolbar.more.bounds),NSMidY(toolbar.more.bounds)) toView:toolbar];
    Check([toolbar hitTest:menuCenter]==toolbar.more,@"shared glass keeps the management button's hit target independent");
    actionButton.enabled=NO;
    Check(glass.effectIsInteractive && toolbar.more.enabled,@"disabling an extension does not disable the shared capsule or its menu");
    toolbar.frame=NSMakeRect(0,0,36,48);
    Check(actionButton.hidden && !glass.hidden && !toolbar.more.hidden && NSMidY(glass.frame)==24 && NSWidth(glass.frame)==30 && NSMaxX(glass.frame)<=36,@"narrow toolbar moves actions into overflow and shrinks and recenters the shared capsule");
    toolbar.frame=NSMakeRect(0,0,20,40);
    Check(glass.hidden && toolbar.more.hidden && actionButton.hidden,@"insufficient room hides the capsule and all controls without clipping");
    toolbar.frame=NSMakeRect(0,0,[toolbar desiredWidth],40);
    Check(!actionButton.hidden && actionButton.enabled && !glass.hidden && NSMidY(glass.frame)==20 && NSWidth(glass.frame)==64,@"resizing restores the action and expands the same shared capsule");
    [toolbar actionClicked:toolbar.buttons[identifier]];
    Check(Until(15,^BOOL{return manager.popupAction.popupWebView!=nil;}),@"native action creates extension popup");
    WKWebView *popup=manager.popupAction.popupWebView;
    __block NSString *popupResult;
    Check(Until(12,^BOOL{popupResult=popup ? Eval(popup,@"document.documentElement.dataset.popupResult") : nil; return popupResult.length>0;}),@"popup executes extension scripts and runtime messaging");
    Check([entry.context hasActiveUserGestureInTab:manager.tabs[@"tab"]],@"initial popup presentation preserves user gesture grant");
    Check(popup && [Eval(popup,@"typeof globalThis.webkit?.messageHandlers?.origami") isEqual:@"undefined"] && !window.visible && !manager.popover.shown,@"popup has no internal bridge and never shows test desktop UI");
    SimulatedPopupFocus=YES;
    Sync(manager,Snapshot(window,web,page,@"tab",NO));
    Check(manager.popupAction && manager.focused==manager.tabs[@"tab"].window && [entry.context hasActiveUserGestureInTab:manager.tabs[@"tab"]],@"focus inside extension popup preserves parent tab and activeTab gesture");
    Eval(popup,@"document.getElementById('regression-increment').click();");
    Check(Until(8,^BOOL{return [Eval(popup,@"document.documentElement.dataset.popupClickCount") isEqual:@"1"];}) && manager.popupAction.popupWebView==popup && [AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-click-count');") intValue]==1,@"popup DOM interaction completes storage and worker round trip while owner window is unfocused");
    NSPopover *nativePopover=manager.popover;
    manager.popover=[FixtureShownPopover new];
    SimulatedPopupFocus=NO;
    Sync(manager,Snapshot(window,web,page,@"tab",NO));
    Check(manager.popupAction.popupWebView==popup && [entry.context hasActiveUserGestureInTab:manager.tabs[@"tab"]],@"shown popup survives synchronous nil-key-window focus handoff");
    SimulatedPopupFocus=YES;
    Until(.05,^BOOL{return NO;});
    Eval(popup,@"document.getElementById('regression-increment').click();");
    Check(Until(8,^BOOL{return [Eval(popup,@"document.documentElement.dataset.popupClickCount") isEqual:@"2"];}) && manager.popupAction.popupWebView==popup && [AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-click-count');") intValue]==2,@"popup becoming focused after deferred reconciliation completes real DOM storage interaction");
    [manager popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:[NSPopover new]]];
    Check(manager.popupAction.popupWebView==popup,@"stale close notification cannot dismiss a newer popup");
    manager.popover=nativePopover;
    SimulatedPopupFocus=NO;
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    Check([AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-menu-create');") boolValue],@"real contextMenus create and removeAll callbacks complete");
    NSMenu *tabMenu=CFBridgingRelease(origami_extensions_tab_menu(handle,(__bridge void *)@"tab"));
    NSMenuItem *command=FindMenuItem(tabMenu,@"Original context command");
    Check(command && command.action && command.target,@"native tab context menu exposes extension command");
    Check([AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-menu-update');") boolValue],@"real contextMenus update resolves");
    tabMenu=CFBridgingRelease(origami_extensions_tab_menu(handle,(__bridge void *)@"tab")); command=FindMenuItem(tabMenu,@"Updated context command");
    Check(command && !FindMenuItem(tabMenu,@"Original context command"),@"native context menu rebuild sees changed title");
    BOOL dispatched=command && [NSApp sendAction:command.action to:command.target from:command];
    __block NSDictionary *menuState;
    Check(dispatched && Until(8,^BOOL{menuState=AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-state');");return [menuState[@"menuClicks"] count]==1;}),@"native context selection delivers exactly one real extension callback");
    NSDictionary *menuEvent=[menuState[@"menuClicks"] firstObject];
    Check([menuEvent[@"id"] isEqual:@"fixture-menu"] && [menuEvent[@"tab"] isKindOfClass:NSNumber.class],@"context callback identifies selected command and regular tab");
    Check([AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-menu-remove');") boolValue],@"contextMenus removeAll resolves after selection");
    tabMenu=CFBridgingRelease(origami_extensions_tab_menu(handle,(__bridge void *)@"tab"));
    Check(!FindMenuItem(tabMenu,@"Updated context command"),@"removed extension commands disappear from native menu");
    manager.popover=[FixtureShownPopover new];
    [manager monitorPopupInteraction];
    Check(manager.popupEventMonitor && manager.popupDeactivateObserver,@"shown popup registers scoped interaction and application-deactivation observers");
    Sync(manager,Snapshot(window,web,page,@"tab",NO));
    Check(Until(2,^BOOL{return manager.popupAction==nil;}) && ![entry.context hasActiveUserGestureInTab:manager.tabs[@"tab"]] && !manager.popupEventMonitor && !manager.popupDeactivateObserver,@"unresolved key-window loss closes popup revokes activeTab and removes observers after deferred reconciliation");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;});
    BRETab *formerTab=manager.tabs[@"tab"];
    Sync(manager,Snapshot(window,web,page,NSNull.null,NO)); Check(!manager.popupAction && !manager.popupTab,@"selection into internal/private context closes popup and clears gesture");
    Check(![entry.context hasActiveUserGestureInTab:formerTab] && !origami_extensions_tab_menu(handle,(__bridge void *)@"missing"),@"selection isolation clears activeTab and refuses unknown tab menus");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    NSDictionary *options=Request(manager,@"extensions.options",@{@"id":identifier});
    Check(options[@"error"]==NSNull.null && manager.options[identifier] && !manager.options[identifier].visible,@"options opens isolated hidden extension view");
    Check([manager.options[identifier].title isEqual:@"Extension: Origami original compatibility fixture"],@"an options window says in its title that it is an extension's page");
    WKWebView *optionsWeb=(WKWebView *)manager.options[identifier].contentView;
    Until(10,^BOOL{return [Eval(optionsWeb,@"typeof browser") isEqual:@"object"];});
    Check([AsyncEval(optionsWeb,@"await browser.action.setPopup({popup:''}); return true;") boolValue],@"fixture switches to popup-free toolbar action");
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    __block NSDictionary *actionState;
    Check(Until(8,^BOOL{actionState=AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-state');");return [actionState[@"actionClicks"] count]==1;}) && !manager.popupAction,@"popup-free toolbar action invokes action.onClicked without manufacturing popup");
    Check([entry.context hasActiveUserGestureInTab:manager.tabs[@"tab"]],@"popup-free action keeps the regular tab user gesture");
    Sync(manager,Snapshot(window,web,page,@"tab",NO));
    Check(!manager.focused,@"background application snapshot has no focused regular window before native action");
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    BOOL backgroundAction=Until(8,^BOOL{actionState=AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-state');");return [actionState[@"actionClicks"] count]==2;});
    NSDictionary *backgroundEvent=[actionState[@"actionClicks"] lastObject];
    NSArray *activeTabs=backgroundEvent[@"activeTabs"];
    Check(backgroundAction && activeTabs.count==1 && [activeTabs.firstObject[@"url"] isEqual:page] && [activeTabs.firstObject[@"id"] isEqual:backgroundEvent[@"id"]] && manager.focused==manager.tabs[@"tab"].window,@"background native action exposes its owner active tab to lastFocusedWindow query");
    BRETab *actionTab=manager.tabs[@"tab"];
    Sync(manager,Snapshot(window,web,page,NSNull.null,NO));
    Check(!manager.focused && ![entry.context hasActiveUserGestureInTab:actionTab] && !manager.popupTab,@"private or internal selection revokes focus and gesture established by background native action");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    if (BRSidebarAvailable()) {
        AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-sidebar-arm');");
        [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
        Check(Until(12,^BOOL{return origami_extensions_sidebar(handle,(__bridge void *)window)!=NULL;}),@"real sidePanel.open presents sidebar from toolbar user gesture");
        if (!origami_extensions_sidebar(handle,(__bridge void *)window)) fprintf(stderr,"sidebar worker state: %s\n",[AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-state');") description].UTF8String);
        NSView *panel=(__bridge NSView *)origami_extensions_sidebar(handle,(__bridge void *)window);
        WKWebView *sidebarWeb=FindWebView(panel);
        Check(sidebarWeb && origami_extensions_sidebar_width(handle,(__bridge void *)window)>0,@"sidebar owns extension web view and reserves native layout width");
        Check(Until(10,^BOOL{return [Eval(sidebarWeb,@"typeof browser") isEqual:@"object"];}) && [Eval(sidebarWeb,@"typeof globalThis.webkit?.messageHandlers?.origami") isEqual:@"undefined"],@"sidebar executes extension APIs without the internal privileged bridge");
        BREPanel *ownedPanel=manager.sidebars[@"window"];
        [ownedPanel.closeButton performClick:nil];
        Check(!origami_extensions_sidebar(handle,(__bridge void *)window) && !ownedPanel.web,@"native sidebar close button releases owned extension view");
        [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
        Until(10,^BOOL{return origami_extensions_sidebar(handle,(__bridge void *)window)!=NULL;});
        Sync(manager,Snapshot(window,web,@"origami://settings/",@"tab",YES));
        Check(!origami_extensions_sidebar(handle,(__bridge void *)window) && origami_extensions_sidebar_width(handle,(__bridge void *)window)==0,@"internal navigation closes sidebar and releases reserved width");
        Sync(manager,Snapshot(window,web,page,@"tab",YES));
        [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
        Check(Until(10,^BOOL{return origami_extensions_sidebar(handle,(__bridge void *)window)!=NULL;}),@"sidebar reopens on regular tab after isolated context closes it");
        Sync(manager,Snapshot(window,privateWeb,page,@"tab",YES));
        Check(!origami_extensions_sidebar(handle,(__bridge void *)window) && manager.tabs.count==0,@"controller-free private view cannot retain sidebar attachment");
        Sync(manager,Snapshot(window,web,page,@"tab",YES));
        AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-sidebar-disarm');");
    } else {
        Check([Eval(optionsWeb,@"typeof browser.sidePanel") isEqual:@"undefined"] && ![entry.context hasPermission:@"sidePanel"],@"compiled-out sidebar API stays unavailable and receives no permission grant");
        BOOL warned=NO; for (NSString *warning in entry.metadata[@"warnings"]) warned |= [warning containsString:@"sidePanel"];
        Check(warned,@"unavailable sidebar support is stated in extension compatibility warnings");
        Check([manager showSidebar:nil context:entry.context window:manager.orderedWindows.firstObject userInteraction:YES]!=nil && !origami_extensions_sidebar(handle,(__bridge void *)window),@"unavailable sidebar presentation returns an error without creating a pane");
    }
    AsyncEval(optionsWeb,@"await browser.action.setPopup({popup:'popup.html'}); return true;");
    // Chromium APIs that extension_compat.js adds, as a store extension's worker uses them.
    NSDictionary *compat=AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-compat');");
    if (![compat isKindOfClass:NSDictionary.class]) fprintf(stderr,"compat: %s errors: %s\n",[compat description].UTF8String,[[entry.context.errors valueForKey:@"localizedDescription"] description].UTF8String);
    Check([compat[@"reasons"][@"CHROME_UPDATE"] isEqual:@"chrome_update"] && [compat[@"reasons"][@"INSTALL"] isEqual:@"install"] && [compat[@"updateEvent"] isEqual:@"function"],@"worker has Chromium's install reasons and update event");
    Check([compat[@"redirect"] isEqual:[NSString stringWithFormat:@"https://%@.chromiumapp.org/oauth2",identifier]] && [@[@"active",@"idle",@"locked"] containsObject:compat[@"idle"]] && [compat[@"primaryDisplays"] intValue]==1,@"worker reads its redirect address, the idle state and the displays");
    NSString *journal=[NSString stringWithContentsOfFile:[manager.diagnostics pathForExtension:identifier] encoding:NSUTF8StringEncoding error:nil];
    Check([compat[@"notification"] isEqual:@"fixture-notice"] && [compat[@"shown"] isEqual:@[@"fixture-notice"]] && [compat[@"cleared"] boolValue] && [journal containsString:@"Original title: Original message"],@"notification is accepted, listed, cleared and kept in the extension's log");
    Check([compat[@"foreignHost"] containsString:@"host not found"],@"no native host answers but Origami's own compatibility channel");
    Check([Eval(optionsWeb,@"chrome.runtime.OnInstalledReason?.UPDATE + '/' + typeof chrome.identity?.launchWebAuthFlow + '/' + typeof chrome.offscreen?.createDocument") isEqual:@"update/function/function"],@"extension pages receive the same compatibility script as the worker");
    NSDictionary *offscreen=AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-offscreen');");
    if (![offscreen isKindOfClass:NSDictionary.class] || !offscreen[@"callbackError"]) fprintf(stderr,"offscreen: %s errors: %s\n",[offscreen description].UTF8String,[[entry.context.errors valueForKey:@"localizedDescription"] description].UTF8String);
    Check(![offscreen[@"before"] boolValue] && [offscreen[@"open"] boolValue] && [offscreen[@"contexts"] count]==1 && [offscreen[@"contexts"][0][@"documentUrl"] isEqual:[entry.context.baseURL.absoluteString stringByAppendingString:@"popup.html"]] && [offscreen[@"otherContexts"] intValue]==0,@"offscreen document opens hidden and is the context getContexts reports");
    Check([offscreen[@"second"] containsString:@"Only a single offscreen document"] && [offscreen[@"foreign"] containsString:@"Invalid URL"] && [offscreen[@"closed"] boolValue] && [offscreen[@"callbackError"] containsString:@"No current offscreen document"] && !manager.offscreen.count,@"offscreen document is single, local to the extension and closes with Chromium's errors");
    // chrome.tabCapture: the API and its rules. No tab is captured yet.
    NSString *captureReport=@"return await browser.runtime.sendMessage('regression-tabcapture');",*captureId=@"return await browser.runtime.sendMessage('regression-tabcapture-id');";
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    NSDictionary *capture=AsyncEval(optionsWeb,captureReport);
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;});
    [manager closePopup];
    Check(![entry.context hasActiveUserGestureInTab:manager.tabs[@"tab"]] && [entry.invoked[@"tab"] isEqual:BROrigin([NSURL URLWithString:page])],@"a toolbar click on a tab is remembered after the popup closes and WebKit's own gesture ends");
    capture=AsyncEval(optionsWeb,captureReport);
    if (![capture isKindOfClass:NSDictionary.class] || !capture[@"active"][@"value"]) fprintf(stderr,"tab capture: %s errors: %s\n",[capture description].UTF8String,[[entry.context.errors valueForKey:@"localizedDescription"] description].UTF8String);
    Check([capture[@"shape"] isEqual:@"function/function/active"] && [capture[@"captured"][@"value"] isEqual:@[]] && [capture[@"zoom"] isEqual:@1],@"worker has Chromium's tabCapture surface, no captured tabs and a tab's real zoom");
    NSString *firstStream=capture[@"targeted"][@"value"],*secondStream=capture[@"active"][@"value"];
    Check(firstStream.length && secondStream.length && ![firstStream isEqual:secondStream] && manager.captureTickets.count==1 && [manager.captureTickets[secondStream].tab isEqual:@"tab"] && [manager.captureTickets[secondStream].extension isEqual:identifier],@"an invoked tab yields a stream ID, by number or as the active tab, and a newer ID replaces the unused one");
    Check([capture[@"unknownTab"][@"failure"] isEqual:@"Error finding tab to capture."] && [capture[@"missingConsumer"][@"failure"] isEqual:@"Invalid tab specified."] && [capture[@"websiteConsumer"][@"failure"] containsString:@"own pages"] && [capture[@"callback"] containsString:@"Error finding tab to capture."],@"unknown tabs and consumers are refused in Chromium's words, through runtime.lastError too");
    Check([capture[@"focused"][@"value"] isEqual:@YES] && LastOperation==2 && [LastIdentifier isEqual:@"tab"],@"windows.update focuses a window by activating its tab");
    Check(![manager takeCaptureTicket:firstStream extension:identifier] && ![manager takeCaptureTicket:secondStream extension:@"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"] && [[manager takeCaptureTicket:secondStream extension:identifier].tab isEqual:@"tab"] && ![manager takeCaptureTicket:secondStream extension:identifier] && !manager.captureTickets.count,@"a stream ID serves its own extension once");
    manager.captureTicketLifetime=0.05;
    NSString *briefStream=AsyncEval(optionsWeb,captureId)[@"value"]; Until(0.2,^BOOL{return NO;});
    Check(briefStream.length && ![manager takeCaptureTicket:briefStream extension:identifier],@"an unused stream ID expires");
    manager.captureTicketLifetime=10;
    // A captured tab reaches an extension page as a video track.
    NSString *look=@"return await captureRegression.look();",*live=@"return await browser.runtime.sendMessage('regression-tabcapture-live');";
    NSString *busy=@"{ const until=performance.now()+%d; while (performance.now()<until); }";
    int (^state)(NSString *)=^int(NSString *tab) { return origami_extensions_capture_state((__bridge void *)manager,(__bridge void *)tab); };
    NSString *(^note)(NSString *)=^NSString *(NSString *tab) { return (__bridge NSString *)origami_extensions_capture_note((__bridge void *)manager,(__bridge void *)tab); };
    BOOL (^silent)(WKWebView *)=^BOOL(WKWebView *view) { return ([view _mediaMutedState]&1)!=0; };
    BOOL (^shows)(WKWebView *,BOOL)=^BOOL(WKWebView *page,BOOL red) {
        return Until(8,^BOOL{ NSDictionary *seen=AsyncEval(page,look); int strong=[seen[red ? @"red" : @"blue"] intValue],weak=[seen[red ? @"blue" : @"red"] intValue]; return strong>180 && weak<80 && [seen[@"green"] intValue]<80; });
    };
    void (^paint)(NSString *)=^(NSString *colour) { Eval(web,[NSString stringWithFormat:@"document.documentElement.style.background=document.body.style.background='%@'; true",colour]); };
    NSDictionary *worker=AsyncEval(optionsWeb,live);
    id foreign=AsyncEval(optionsWeb,@"return await new Promise(resolve => { const port=chrome.runtime.connectNative('com.example.host'); port.onDisconnect.addListener(() => resolve(String(port.error?.message))); });");
    if (![foreign isKindOfClass:NSString.class] || ![foreign containsString:@"host not found"]) fprintf(stderr,"foreign host over a port: %s\n",[foreign description].UTF8String);
    Check([foreign isKindOfClass:NSString.class] && [foreign containsString:@"host not found"] && !manager.captures.count,@"the channel that carries a captured tab connects to no native host");
    Check([Eval(optionsWeb,@"typeof chrome.tabCapture.capture") isEqual:@"function"] && [worker[@"capture"] isEqual:@"undefined"] && [worker[@"captured"] isEqual:@[]],@"only a page can capture, and nothing is captured before one does");
    paint(@"rgb(255,0,0)");
    NSDictionary *started=AsyncEval(optionsWeb,@"return await captureRegression.start();");
    BRECapture *running=manager.captures.firstObject;
    if (![started[@"tracks"] isEqual:@"video:live"]) fprintf(stderr,"capture start: %s\n",[started description].UTF8String);
    Check([started[@"tracks"] isEqual:@"video:live"] && manager.captures.count==1 && [running.tab isEqual:@"tab"] && [running.extension isEqual:identifier] && !manager.captureTickets.count,@"a stream ID becomes a live video track of its tab in an extension page, and is spent");
    Check(shows(optionsWeb,YES),@"the track shows the tab's page");
    Check(!manager.captureSound && !manager.captureSoundTimer && manager.captureActivity,@"a capture without sound listens to nothing, and keeps Origami from being slowed in the background");
    Check(state(@"tab")==1 && [note(@"tab") isEqual:@"Origami original compatibility fixture is recording this tab"] && !state(@"another") && !note(@"another") && !silent(optionsWeb),@"a tab recorded in pictures alone is marked as recorded, and nothing is silenced for it");
    NSDictionary *seen=AsyncEval(optionsWeb,look);
    if (!shows(optionsWeb,YES)) fprintf(stderr,"captured frame: %s\n",[seen description].UTF8String);
    Check([seen[@"width"] intValue]>=640 && [seen[@"width"] intValue]*3==[seen[@"height"] intValue]*4 && [seen[@"statuses"] isEqual:@"active"],@"the track has the tab's own shape and size, and its page hears that it is active");
    [web evaluateJavaScript:[NSString stringWithFormat:busy,800] completionHandler:nil];
    paint(@"rgb(0,0,255)");
    Check(shows(optionsWeb,NO),@"the track follows the page, also after the page stopped answering for a moment");
    NSUInteger before=running.shot; Until(1,^BOOL{return NO;}); NSUInteger made=running.shot-before;
    fprintf(stdout,"tab capture made %lu frames in a second\n",(unsigned long)made);
    Check(made>=5 && made<=31,@"frames come steadily and no faster than thirty a second");
    [optionsWeb evaluateJavaScript:[NSString stringWithFormat:busy,1500] completionHandler:nil];
    Until(0.5,^BOOL{return NO;}); before=running.shot; Until(0.7,^BOOL{return NO;});
    Check(running.shot-before<=1 && running.sent && running.held,@"a page too busy to draw holds Origami to the frames already made");
    Check(Until(5,^BOOL{return running.shot>before+5;}),@"frames flow again once that page answers");
    worker=AsyncEval(optionsWeb,live);
    Check([worker[@"captured"] isEqual:@[@{@"tabId":worker[@"tab"] ?: @"",@"status":@"active",@"fullscreen":@NO}]] && [worker[@"again"][@"failure"] isEqual:@"Cannot capture a tab with an active stream."],@"the worker sees the captured tab, which Chromium does not let it capture twice");
    Check([AsyncEval(optionsWeb,@"return await captureRegression.open();")[@"failure"] isEqual:@"AbortError: Error starting tab capture"] && manager.captures.count==1,@"a used stream ID starts no second capture");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Check(Until(5,^BOOL{return !manager.captures.count;}) && !manager.captureWatch && [AsyncEval(optionsWeb,look)[@"statuses"] isEqual:@"active,stopped"],@"stopping the track ends the capture");
    // Sound reaches the page as an audio track.
    NSString *listen=@"return await captureRegression.listen([440,1000]);";
    BRSoundPermission=TestPermission;
    double pageRate=[AsyncEval(optionsWeb,@"const context=new AudioContext(); const rate=context.sampleRate; await context.close(); return rate;") doubleValue];
    __block NSDictionary *heard;
    BOOL (^hears)(WKWebView *,double)=^BOOL(WKWebView *listener,double level) { return Until(10,^BOOL{ heard=AsyncEval(listener,listen); return Carries(heard,level); }); };
    manager.captureSoundClass=TestTone.class; ToneRate=pageRate;
    started=AsyncEval(optionsWeb,@"return await captureRegression.start({maxFrameRate:5},true);");
    running=ToneTaker=manager.captures.firstObject;
    // The tone keeps to the page's audio clock, which the page reads fifty times a second from here on. It reads
    // none before, because a capture begins differently in a page that already plays sound.
    NSTimer *clock=[NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *timer) {
        [optionsWeb evaluateJavaScript:@"captureRegression.ahead()" completionHandler:^(id ahead,NSError *error) { if ([ahead isKindOfClass:NSNumber.class]) ToneAhead=[ahead doubleValue]; }];
    }];
    Check([started[@"tracks"] isEqual:@"audio:live,video:live"] && running.audio && running.video && Until(5,^BOOL{return manager.captureSound!=nil;}) && TonesMade==1,@"a capture that asks for sound gets an audio track beside the video one");
    Check(hears(optionsWeb,0.25),@"the audio track carries the sound, left and right each on its side");
    // Whether the track plays whole for two thirds of a second after `first` ran. A gap is Origami's own doing,
    // unless the Mac held sound up shortly before, as a busy one does. Then the track is looked at again.
    BOOL (^whole)(void (^)(void))=^BOOL(void (^first)(void)) {
        for (int look=0;look<4;look++) {
            if (first) first();
            Until(0.8,^BOOL{return NO;}); heard=AsyncEval(optionsWeb,listen);
            if (Carries(heard,0.25) && !Jumps(heard)) return YES;
            fprintf(stdout,"tab capture sound had a gap, %s: %s\n",NSProcessInfo.processInfo.systemUptime-ToneLate<1.5 ? "after the Mac held sound up" : "with every piece in time",Text(heard).UTF8String);
            if (NSProcessInfo.processInfo.systemUptime-ToneLate>=1.5) return NO;
        }
        return NO;
    };
    Check(whole(nil),@"pieces of sound join up with nothing lost, doubled or out of place");
    fprintf(stdout,"tab capture sound at %.0f Hz: %s\n",pageRate,Text(heard).UTF8String);
    void (^hush)(BOOL)=^(BOOL quiet) { ToneHushed=quiet ? Tone.due : NSUIntegerMax; };
    // How far the track is behind the tab, which must lie between `least` and `most`. After a Mac held sound up,
    // the track plays what arrived late and lets go of what it cannot catch up on, and a measure taken meanwhile
    // tells how long the Mac was busy, not how Origami keeps time: the failures seen beside other tests read
    // 1.1 to 1.3 seconds. So the track is measured once nothing has held sound up for two and a half seconds,
    // which is longer than it takes to catch up, and again if sound was held up during the measure itself.
    double (^lag)(double,double)=^double(double least,double most) {
        double measured=0;
        for (int look=0;look<4;look++) {
            NSTimeInterval asked=NSProcessInfo.processInfo.systemUptime;
            Until(15,^BOOL{return NSProcessInfo.processInfo.systemUptime-MAX(ToneLate,look ? asked : 0)>=2.5;});
            NSTimeInterval began=NSProcessInfo.processInfo.systemUptime;
            measured=Behind(optionsWeb,0.25,hush);
            if (measured>least && measured<most) break;
            BOOL held=ToneLate>=began;
            fprintf(stdout,"tab capture sound was %.0f ms behind its source, %s\n",measured*1000,held ? "while the Mac held sound up" : "with every piece in time");
            if (!held) break;
        }
        return measured;
    };
    double behind=lag(0.2,0.5);
    fprintf(stdout,"tab capture sound is %.0f ms behind its source\n",behind*1000);
    Check(behind>0.2 && behind<0.5,@"the sound in the track is behind the tab by its head start of a fifth of a second, and by less than half a second");
    Check(whole(^{ usleep(100000); }),@"a Origami held up for a tenth of a second leaves no gap in the sound");
    NSDictionary *file=AsyncEval(optionsWeb,@"return await captureRegression.record(2);");
    fprintf(stdout,"tab capture kept by a MediaRecorder: %s\n",Text(file).UTF8String);
    Check(silent(optionsWeb) && [file[@"seconds"] doubleValue]>1.5 && [file[@"sides"] count] && [file[@"sides"][0] doubleValue]>0.1 && [file[@"sides"][0] doubleValue]<0.4 && [file[@"width"] intValue]>=320,@"a MediaRecorder in the page, which Origami keeps silent, saves a file with the tab's sound and picture");
    [optionsWeb evaluateJavaScript:[NSString stringWithFormat:busy,2000] completionHandler:nil];
    Until(1.6,^BOOL{return NO;});
    Check(running.unheard==25,@"a page too busy to listen is owed no more than a second of sound");
    Check(Until(10,^BOOL{ heard=AsyncEval(optionsWeb,listen); return Carries(heard,0.25) && !Jumps(heard); }) && running.unheard<25,@"sound flows whole again once that page answers");
    // Sound that was not let go would stay more than a second behind.
    behind=lag(0.05,0.8);
    fprintf(stdout,"tab capture sound is %.0f ms behind its source after the page was held up\n",behind*1000);
    Check(behind>0.05 && behind<0.8,@"and is well under a second behind the tab again, having let go of what it could not catch up on");
    [clock invalidate];
    ToneRate=32000; Tone.stale=YES;
    Check(Until(3,^BOOL{return TonesMade==2 && TonesStopped==1 && manager.captureSound.rate==32000;}) && hears(optionsWeb,0.25),@"a source whose sound changed is replaced, and the track keeps its pitch at the new sample rate");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Check(Until(5,^BOOL{return !manager.captures.count && TonesStopped==2;}) && !manager.captureSound && !manager.captureSoundTimer && !manager.captureActivity,@"the source of sound goes with the last capture that wanted it");
    ToneRate=pageRate;
    started=AsyncEval(optionsWeb,@"return await captureRegression.start({},true,false);");
    running=manager.captures.firstObject;
    Check([started[@"tracks"] isEqual:@"audio:live"] && hears(optionsWeb,0.25) && !running.video && !running.shot,@"sound can be captured alone, and no picture is taken for it");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Until(5,^BOOL{return !manager.captures.count;});
    // Where macOS does not let Origami record sound.
    Permission=1; LastNotice=nil;
    Check([AsyncEval(optionsWeb,@"return await captureRegression.start({},true);")[@"failure"] isEqual:@"AbortError: Error starting tab capture"] && !manager.captures.count && [LastIdentifier isEqual:@"tab"] && [LastNotice hasPrefix:@"macOS does not let Origami record sound, so Origami original compatibility fixture cannot record this tab. Allow Origami under System Settings"],@"where macOS does not let Origami record sound, a recording with sound does not start, and the user reads why and what to do");
    started=AsyncEval(optionsWeb,@"return await captureRegression.start();");
    Check([started[@"tracks"] isEqual:@"video:live"] && manager.captures.count==1,@"pictures alone are still recorded there");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Until(5,^BOOL{return !manager.captures.count;});
    Permission=2; LastNotice=nil;
    started=AsyncEval(optionsWeb,@"return await captureRegression.start({},true,false);");
    Check([started[@"tracks"] isEqual:@"audio:live"] && manager.captures.count==1 && !LastNotice && hears(optionsWeb,0.25),@"on a Mac that was never asked, the recording starts, which is when macOS asks");
    Permission=1;
    Check(Until(5,^BOOL{return !manager.captures.count && LastNotice;}) && !state(@"another") && !silent(optionsWeb) && Until(5,^BOOL{return [AsyncEval(optionsWeb,@"return captureRegression.ended;") boolValue];}),@"and a no to that question stops it, tells the user and the page, and lets the other pages sound again");
    Permission=2; LastNotice=nil;
    AsyncEval(optionsWeb,@"return await captureRegression.start({},true,false);");
    Check(hears(optionsWeb,0.25),@"a recording starts again where macOS has yet to ask");
    NSUInteger asked=TonesMade;
    Permission=0;
    Check(Until(5,^BOOL{return TonesMade==asked+1;}) && manager.captures.count==1 && hears(optionsWeb,0.25) && !LastNotice.length,@"and a yes to that question makes Origami listen anew, in case what it listened to before the answer stays silent");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Until(5,^BOOL{return !manager.captures.count;});
    Permission=2; ToneDelay=0.25; NSUInteger inFlight=TonesMade;
    AsyncEval(optionsWeb,@"return await captureRegression.start({},true,false);");
    Permission=0; ToneDelay=0; [manager tendCaptureSound];
    Check(Until(5,^BOOL{return TonesMade==inFlight+2 && manager.captureSound!=nil;}) && hears(optionsWeb,0.25),@"a yes that arrives while Origami is still opening a pre-approval sound source replaces it too");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Until(5,^BOOL{return !manager.captures.count;});
    // Only with --tap: the real tap, on this test's own GPU process, while the
    // tab plays a quiet tone on each side. macOS may ask whether the app that
    // started the test may record system audio.
    if (NSProcessInfo.processInfo.environment[@"ORIGAMI_TEST_TAP"]) {
        manager.captureSoundClass=CountedTap.class; BRSoundPermission=BRAskSoundPermission;
        fprintf(stdout,"tap: macOS says %d about recording sound (0 yes, 1 no, 2 not asked yet)\n",BRSoundPermission());
        NSString *play=@"const context=new AudioContext(); await Promise.race([context.resume(),new Promise(resolve=>setTimeout(resolve,3000))]); const sides=context.createChannelMerger(2),loud=context.createGain(); loud.gain.value=0.005; [440,1000].forEach((hertz,side)=>{ const tone=context.createOscillator(); tone.frequency.value=hertz; tone.connect(sides,0,side); tone.start(); }); sides.connect(loud); loud.connect(context.destination); globalThis.regressionTone={context,loud}; return context.state+' at '+context.sampleRate+' Hz';";
        fprintf(stdout,"tap: the tab plays, %s\n",[[AsyncEval(web,play) description] UTF8String]);
        NSTimeInterval asked=NSProcessInfo.processInfo.systemUptime;
        started=AsyncEval(optionsWeb,@"return await captureRegression.start({maxFrameRate:5},true);");
        BOOL tapped=Until(90,^BOOL{return manager.captureSound!=nil;});
        fprintf(stdout,"tap: %s after %.1f s, at %.0f Hz; the page plays at %.0f Hz\n",tapped ? "listening" : "NOT listening",NSProcessInfo.processInfo.systemUptime-asked,manager.captureSound.rate,pageRate);
        NSTimeInterval timed=NSProcessInfo.processInfo.systemUptime; BOOL stale=NO;
        for (int index=0;index<100;index++) stale=stale || manager.captureSound.stale;
        fprintf(stdout,"tap: asking whether it went stale takes %.0f microseconds\n",(NSProcessInfo.processInfo.systemUptime-timed)*1e4);
        Check(tapped && !stale && hears(optionsWeb,0.005),@"the real tap hears the tab, left and right each on its side");
        // A second page plays the same tones on the opposite sides, so whatever
        // the tap hears of it shows as each tone on the wrong side.
        WKWebView *loud=[[WKWebView alloc] initWithFrame:web.frame configuration:configuration];
        NSWindow *loudWindow=[[NSWindow alloc] initWithContentRect:web.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; loudWindow.releasedWhenClosed=NO; loudWindow.contentView=loud;
        [loud loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:page]]];
        Until(10,^BOOL{return !loud.loading && loud.URL!=nil;});
        fprintf(stdout,"tap: a second page plays, %s\n",[[AsyncEval(loud,[play stringByReplacingOccurrencesOfString:@"[440,1000]" withString:@"[1000,440]"]) description] UTF8String]);
        BOOL (^mixed)(void)=^BOOL{ return Until(10,^BOOL{ heard=AsyncEval(optionsWeb,listen); return [heard[@"sides"][0][@"other"] doubleValue]>0.0025 && [heard[@"sides"][1][@"other"] doubleValue]>0.0025; }); };
        Check(mixed(),@"a second page that sounds is in what the tap hears");
        BRSilence(loud,YES);
        Check(hears(optionsWeb,0.005),@"a page Origami silences is gone from what the tap hears");
        fprintf(stdout,"tap: the silenced page %s as playing audio\n",[loud _isPlayingAudio] ? "still counts" : "no longer counts");
        BRSilence(loud,NO);
        Check(mixed(),@"and is back in it when Origami lets it sound");
        BRSilence(loud,YES);
        // A recorder that plays the tab back to its user. Were its page not
        // silent, the tap would hear the tab again and again, each time later.
        fprintf(stdout,"tap: the recording page plays the tab back, %s, its page %s\n",[[AsyncEval(optionsWeb,@"const replay=new AudioContext(); await Promise.race([replay.resume(),new Promise(resolve=>setTimeout(resolve,3000))]); replay.createMediaStreamSource(captureRegression.stream).connect(replay.destination); globalThis.regressionReplay=replay; return replay.state;") description] UTF8String],silent(optionsWeb) ? "silent" : "NOT silent");
        void (^soften)(BOOL)=^(BOOL quiet) { Eval(web,[NSString stringWithFormat:@"regressionTone.loud.gain.value=%f; true",quiet ? 0.001 : 0.005]); };
        fprintf(stdout,"tap: the sound is %.0f ms behind the tab\n",Behind(optionsWeb,0.005,soften)*1000);
        Until(1.5,^BOOL{return NO;});
        NSUInteger looks=0,whole=0,jumps=0,frames=TapFrames,drains=TapDrains; NSTimeInterval began=NSProcessInfo.processInfo.systemUptime;
        while (NSProcessInfo.processInfo.systemUptime-began<45) {
            Until(0.5,^BOOL{return NO;});
            heard=AsyncEval(optionsWeb,listen); looks++; jumps+=Jumps(heard);
            if (Carries(heard,0.005) && !Jumps(heard)) whole++; else fprintf(stdout,"tap: %s\n",Text(heard).UTF8String);
        }
        NSTimeInterval lasted=NSProcessInfo.processInfo.systemUptime-began;
        fprintf(stdout,"tap: %lu of %lu looks over %.0f s found the sound whole, %lu jumps; %.0f samples a second in %.1f pieces a second\n",(unsigned long)whole,(unsigned long)looks,lasted,(unsigned long)jumps,(TapFrames-frames)/lasted,(TapDrains-drains)/lasted);
        Check(whole==looks && silent(optionsWeb),@"the tapped sound stays whole for most of a minute, while the page that records it plays it back into nothing");
        fprintf(stdout,"tap: the sound is %.0f ms behind the tab at the end\n",Behind(optionsWeb,0.005,soften)*1000);
        pid_t gpu=[web _gpuProcessIdentifier]; id<BRECaptureSound> first=manager.captureSound;
        kill(gpu,SIGKILL);
        BOOL replaced=Until(20,^BOOL{ pid_t now=[web _gpuProcessIdentifier]; return now && now!=gpu && manager.captureSound && manager.captureSound!=first; });
        BOOL returned=replaced && hears(optionsWeb,0.005);
        fprintf(stdout,"tap: GPU process %d killed, %s; the tab's tone %s by itself\n",gpu,replaced ? "a new tap listens to its successor" : "NO new tap",returned ? "came back" : "did not come back");
        if (replaced && !returned) { fprintf(stdout,"tap: the tab plays again, %s\n",[[AsyncEval(web,play) description] UTF8String]); returned=hears(optionsWeb,0.005); }
        fprintf(stdout,"tap: after that, the silenced page %s as playing audio\n",[loud _isPlayingAudio] ? "counts" : "does not count");
        Check(replaced && returned,@"when WebKit's GPU process is replaced, a new tap hears the tab and still nothing of the silenced pages");
        AsyncEval(optionsWeb,@"return captureRegression.stop();");
        Check(Until(5,^BOOL{return !manager.captures.count;}) && !manager.captureSound,@"the tap goes with its capture");
        Until(1,^BOOL{return NO;});
        fprintf(stdout,"%lu checks, %lu failures\n",(unsigned long)Checks,(unsigned long)Failures);
        return Failures ? 1 : 0;
    }
    started=AsyncEval(optionsWeb,@"return await captureRegression.start({maxWidth:320,maxHeight:180,maxFrameRate:5});");
    seen=shows(optionsWeb,NO) ? AsyncEval(optionsWeb,look) : nil;
    Check([seen[@"width"] intValue]==240 && [seen[@"height"] intValue]==180 && manager.captures.firstObject.interval==0.2,@"the track fits inside the size the extension asks for and keeps to its frame rate");
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Until(5,^BOOL{return !manager.captures.count;});
    started=AsyncEval(optionsWeb,@"return await captureRegression.start({maxWidth:'320',maxHeight:'180',maxFrameRate:'5'});");
    seen=shows(optionsWeb,NO) ? AsyncEval(optionsWeb,look) : nil;
    Check([seen[@"width"] intValue]==240 && [seen[@"height"] intValue]==180 && manager.captures.firstObject.interval==0.2,@"numeric string mandatory constraints are honoured like numbers");
    NSDictionary *refused=AsyncEval(optionsWeb,@"const empty=await new Promise(resolve=>chrome.tabCapture.capture({},stream=>resolve({stream:stream===null,error:chrome.runtime.lastError?.message}))); const busy=await new Promise(resolve=>chrome.tabCapture.capture({video:true},stream=>resolve({stream:stream===null,error:chrome.runtime.lastError?.message}))); let mixed; try { await navigator.mediaDevices.getUserMedia({video:{mandatory:{chromeMediaSource:'tab',chromeMediaSourceId:'unused'}},audio:true}); mixed='ok'; } catch (error) { mixed=error.name; } return {empty,busy,mixed};");
    Check([refused[@"empty"][@"stream"] boolValue] && [refused[@"empty"][@"error"] containsString:@"Capture failed. No media types specified."] && [refused[@"busy"][@"stream"] boolValue] && [refused[@"busy"][@"error"] containsString:@"Cannot capture a tab with an active stream."] && [refused[@"mixed"] isEqual:@"InvalidStateError"],@"tabCapture.capture reports failures through runtime.lastError and mixed device-and-tab getUserMedia is rejected");
    Sync(manager,@[@{@"id":@"window",@"native":window,@"selected":@"other",@"focused":@YES,@"tabs":@[@{@"id":@"other"}]}]);
    Check(!manager.captures.count && Until(5,^BOOL{ NSDictionary *after=AsyncEval(optionsWeb,look); return [after[@"ended"] boolValue] && [after[@"state"] isEqual:@"ended"]; }),@"closing the tab ends its track and tells the page");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;});
    [manager closePopup];
    NSString *unspent=AsyncEval(optionsWeb,captureId)[@"value"];
    FixtureWeb *drifted=[[FixtureWeb alloc] initWithFrame:web.frame configuration:configuration]; drifted.fixtureURL=[NSURL URLWithString:@"https://drifted.example.test/"];
    manager.tabs[@"tab"].web=drifted;
    Check(unspent.length && ![manager takeCaptureTicket:unspent extension:identifier],@"a stream ID cannot be spent after its tab navigated to another origin before sync");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    started=AsyncEval(optionsWeb,@"return await captureRegression.start({maxFrameRate:5},true);");
    running=manager.captures.firstObject;
    Eval(optionsWeb,@"globalThis.clonedVideo=captureRegression.stream.getVideoTracks()[0].clone(); globalThis.cloneEnded=false; clonedVideo.addEventListener('ended',()=>{globalThis.cloneEnded=true;}); captureRegression.stream.getVideoTracks()[0].stop(); captureRegression.stream.getAudioTracks()[0].stop(); captureRegression.stream=new MediaStream([clonedVideo]); true");
    paint(@"rgb(255,0,0)");
    Check(Until(5,^BOOL{return !running.audio && !manager.captureSound;}) && running.video && manager.captures.count==1 && !state(@"another") && shows(optionsWeb,YES),@"stopping the audio track and original video track leaves a cloned video track live and lets other tabs sound");
    paint(@"rgb(0,0,255)");
    Sync(manager,Snapshot(window,web,@"origami://settings/",@"tab",YES));
    Check(!manager.captures.count && Concealed(manager,@"tab") && Until(5,^BOOL{return [Eval(optionsWeb,@"Boolean(globalThis.cloneEnded && clonedVideo.readyState==='ended')") boolValue];}),@"navigating a captured tab to an internal page ends its capture and any cloned tracks");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;});
    [manager closePopup];
    AsyncEval(optionsWeb,@"await chrome.offscreen.createDocument({url:'popup.html',reasons:['USER_MEDIA'],justification:'Original fixture'}); return true;");
    WKWebView *recorder=manager.offscreen[identifier].web;
    Check(recorder.window && !recorder.window.visible && [AsyncEval(recorder,@"const context=new AudioContext(); await Promise.race([context.resume(),new Promise(resolve=>setTimeout(resolve,3000))]); const state=context.state; await context.close(); return state;") isEqual:@"running"],@"an offscreen document sits in a window that is never shown, where audio can start");
    // _WKMediaCaptureDevicesMuted is 2: what WebKit mutes of a page's camera and microphone is not Origami's to change.
    [optionsWeb _setPageMuted:2];
    NSUInteger told=Changes; manager.changed=Changed;
    started=AsyncEval(recorder,@"return await captureRegression.start({},true);");
    Check([started[@"tracks"] isEqual:@"audio:live,video:live"] && shows(recorder,NO) && hears(recorder,0.25) && manager.captures.count==1 && Changes>told,@"an offscreen document receives a captured tab, its picture and its sound, and Origami is told that a recording began");
    // While the sound of a tab is recorded, the rest of Origami is silent.
    FixtureWeb *beside=[[FixtureWeb alloc] initWithFrame:web.frame configuration:configuration]; beside.fixtureURL=[NSURL URLWithString:@"https://beside.example.test/"];
    Sync(manager,@[@{@"id":@"window",@"native":window,@"selected":@"tab",@"focused":@YES,@"tabs":@[@{@"id":@"tab",@"web":web,@"url":page,@"title":@"Fixture"},@{@"id":@"beside",@"web":beside,@"url":beside.fixtureURL.absoluteString,@"title":@"Beside"}]}]);
    NSString *fixtureName=entry.metadata[@"name"]; entry.metadata[@"name"]=@"Recorder: test notes"; manager.changed=Changed;
    Check(manager.captures.count==1 && state(@"tab")==1 && state(@"beside")==2 && state(@"private")==2 && [note(@"tab") isEqual:@"Recorder is recording this tab"] && [note(@"beside") isEqual:@"Muted while Recorder records another tab"],@"while the sound of a tab is recorded, every other tab is to be silent, also one that extensions never hear of");
    Check(silent(recorder) && [optionsWeb _mediaMutedState]==3 && hears(recorder,0.25),@"extensions' own pages are silent meanwhile, and the one that records still receives the tab's sound");
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Check(Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;}) && silent(manager.popupAction.popupWebView),@"an extension page opened during the recording is silent from the start");
    [manager closePopup];
    NSArray *(^offered)(NSString *,NSMenu *)=^NSArray *(NSString *tab,NSMenu *menu) { origami_extensions_capture_menu((__bridge void *)manager,(__bridge void *)tab,(__bridge void *)menu); return [menu.itemArray valueForKey:@"title"]; };
    void (^choose)(NSMenuItem *)=^(NSMenuItem *item) { [NSApp sendAction:item.action to:item.target from:item]; };
    NSMenu *besideMenu=[NSMenu new]; [besideMenu addItemWithTitle:@"Close Tab" action:NULL keyEquivalent:@""];
    NSArray *choices=@[@"Unmute This Tab and Record It Too",@"Stop Recorder Recording",@"",@"Close Tab"];
    Check([offered(@"beside",besideMenu) isEqual:choices] && [offered(@"beside",besideMenu) isEqual:choices] && [offered(@"private",[NSMenu new]) isEqual:@[@"Stop Recorder Recording"]] && [offered(@"tab",[NSMenu new]) isEqual:@[@"Stop Recorder Recording"]],@"a silenced tab's menu offers to let it sound and be recorded, or to stop the recording; a private tab's and the recorded tab's only to stop it");
    void (^leave)(NSString *)=^(NSString *stream) { BRECaptureTicket *ticket=[BRECaptureTicket new]; ticket.extension=identifier; ticket.tab=@"beside"; ticket.expires=NSProcessInfo.processInfo.systemUptime+10; manager.captureTickets[stream]=ticket; };
    leave(@"second-sound");
    Check([AsyncEval(optionsWeb,@"captureRegression.id='second-sound'; return await captureRegression.open({},true,false);")[@"failure"] isEqual:@"AbortError: Error starting tab capture"] && manager.captures.count==1,@"the sound of a second tab is not recorded while that of the first is, because macOS gives Origami one mix of both");
    leave(@"second-picture");
    Check([AsyncEval(optionsWeb,@"captureRegression.id='second-picture'; return await captureRegression.open({maxFrameRate:5},false,true);")[@"tracks"] isEqual:@"video:live"] && manager.captures.count==2 && state(@"beside")==3 && [note(@"beside") isEqual:@"Recorder is recording this tab"],@"a second tab can be recorded in pictures meanwhile, and stays silent");
    NSUInteger changes=Changes;
    AsyncEval(optionsWeb,@"return captureRegression.stop();");
    Check(Until(5,^BOOL{return manager.captures.count==1;}) && state(@"beside")==2 && Changes>changes,@"and is only silent again when its pictures stop");
    changes=Changes; choose(besideMenu.itemArray[0]);
    Check(state(@"beside")==1 && state(@"tab")==1 && state(@"private")==2 && [note(@"beside") isEqual:@"Recorder is recording the sound of this tab too"] && [offered(@"beside",besideMenu).firstObject isEqual:@"Mute This Tab Again"] && Changes>changes,@"a tab the user lets sound is recorded too, and says so");
    choose(besideMenu.itemArray[0]);
    NSMenuItem *forged=[NSMenuItem new]; forged.representedObject=@"private"; [manager captureHearClicked:forged];
    Check(state(@"beside")==2 && [offered(@"beside",besideMenu) isEqual:choices] && state(@"private")==2 && !manager.captureHeard.count,@"that tab can be silenced again, and a tab in a private window is never let into a recording");
    choose(besideMenu.itemArray[0]);
    Sync(manager,@[@{@"id":@"window",@"native":window,@"selected":@"tab",@"focused":@YES,@"tabs":@[@{@"id":@"tab",@"web":web,@"url":page,@"title":@"Fixture"},@{@"id":@"beside",@"web":beside,@"url":@"origami://settings/",@"title":@"Settings"}]}]);
    Check(!manager.captureHeard.count && state(@"beside")==2,@"a tab the user let sound is silenced again if it navigates to an internal page");
    Sync(manager,@[@{@"id":@"window",@"native":window,@"selected":@"tab",@"focused":@YES,@"tabs":@[@{@"id":@"tab",@"web":web,@"url":page,@"title":@"Fixture"},@{@"id":@"beside",@"web":beside,@"url":beside.fixtureURL.absoluteString,@"title":@"Beside"}]}]);
    offered(@"beside",besideMenu); choose(besideMenu.itemArray[0]); changes=Changes;
    choose(FindMenuItem(besideMenu,@"Stop Recorder Recording"));
    Check(!manager.captures.count && !state(@"tab") && !state(@"beside") && !state(@"private") && !manager.captureHeard.count && !silent(recorder) && [optionsWeb _mediaMutedState]==2 && [offered(@"beside",besideMenu) isEqual:@[@"Close Tab"]] && Changes>changes && Until(5,^BOOL{return [AsyncEval(recorder,look)[@"ended"] boolValue];}),@"stopping the recording from a tab's menu ends the capture, tells its page, and lets every page sound again with nothing remembered");
    entry.metadata[@"name"]=fixtureName; manager.changed=NULL; [optionsWeb _setPageMuted:0];
    started=AsyncEval(recorder,@"return await captureRegression.start({},true);");
    Check([started[@"tracks"] isEqual:@"audio:live,video:live"] && state(@"beside")==2,@"a recording can start again after the user stopped one");
    NSWindow *recorderWindow=recorder.window;
    [manager webView:recorder didFailProvisionalNavigation:(WKNavigation *)[NSObject new] withError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]];
    Check(manager.offscreen[identifier].web==recorder && manager.captures.count==1,@"a cancelled navigation after an offscreen document loaded does not close it or its capture");
    AsyncEval(optionsWeb,@"await chrome.offscreen.closeDocument(); return true;");
    Check(Until(5,^BOOL{return !manager.captures.count;}) && !manager.captureSoundTimer && !recorderWindow.contentView && !recorderWindow.visible,@"a capture ends with the page that held it, and closing the offscreen document detaches its hidden window");
    id handed=AsyncEval(optionsWeb,@"const stream=await new Promise(resolve=>chrome.tabCapture.capture({video:true,videoConstraints:{mandatory:{maxFrameRate:5}}},resolve)); captureRegression.stream=stream; return stream ? stream.getTracks().map(track=>track.kind+':'+track.readyState).join() : 'none';");
    Check([handed isEqual:@"video:live"] && manager.captures.count==1 && manager.captures.firstObject.interval==0.2,@"tabCapture.capture hands a page the active tab's stream");
    FixtureWeb *elsewhere=[[FixtureWeb alloc] initWithFrame:web.frame configuration:configuration]; elsewhere.fixtureURL=[NSURL URLWithString:@"https://elsewhere.example.test/"];
    Sync(manager,Snapshot(window,elsewhere,elsewhere.URL.absoluteString,@"tab",YES));
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    Check(!entry.invoked.count && [AsyncEval(optionsWeb,captureId)[@"failure"] hasPrefix:@"Extension has not been invoked for the current page"] && !manager.captureTickets.count,@"a tab that left its origin has to be invoked again, even after it returns");
    Check(manager.captures.count==1,@"a capture already running follows its tab to another origin, as in Chromium");
    Check([AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-auth-silent');") containsString:@"User interaction required"] && !manager.authFlows.count,@"silent web auth flow is refused and opens nothing");
    __block NSWindow *authWindow; __block WKWebView *authWeb; __block NSURL *authURL;
    OpenWindow=^NSWindow *(NSURL *url) {
        authURL=url; authWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,300) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; authWindow.releasedWhenClosed=NO;
        authWeb=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,400,300) configuration:configuration]; authWindow.contentView=authWeb;
        Sync(manager,[Snapshot(window,web,page,@"tab",NO) arrayByAddingObject:@{@"id":@"auth-window",@"native":authWindow,@"selected":@"auth-tab",@"focused":@YES,@"tabs":@[@{@"id":@"auth-tab",@"web":authWeb,@"url":url.absoluteString,@"title":@"Sign in"}]}]);
        return authWindow;
    };
    AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-auth-start');");
    Check(Until(8,^BOOL{return manager.authFlows.count==1;}) && [authURL.host isEqual:@"auth.example.test"] && manager.authKeepAlive.valid && LastOperation==7,@"interactive web auth flow opens its page in a pop-up window and keeps the worker awake");
    NSURL *redirect=[NSURL URLWithString:[NSString stringWithFormat:@"https://%@.chromiumapp.org/oauth2?code=fixture-code",identifier]];
    Check(!origami_extensions_claims_navigation(handle,(__bridge void *)authWeb,(__bridge void *)[NSURL URLWithString:@"https://auth.example.test/consent"]) && !origami_extensions_claims_navigation(handle,(__bridge void *)web,(__bridge void *)redirect) && !origami_extensions_claims_navigation(handle,(__bridge void *)authWeb,(__bridge void *)[NSURL URLWithString:@"https://bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.chromiumapp.org/oauth2"]) && manager.authFlows.count==1,@"only the sign-in tab's own redirect address ends a web auth flow");
    LastOperation=-1;
    Check(origami_extensions_claims_navigation(handle,(__bridge void *)authWeb,(__bridge void *)redirect) && !manager.authFlows.count && !manager.authKeepAlive,@"redirect address is claimed instead of loaded");
    __block NSDictionary *auth;
    Check(Until(8,^BOOL{auth=AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-auth-result');");return [auth isKindOfClass:NSDictionary.class];}) && [auth[@"url"] isEqual:redirect.absoluteString] && Until(5,^BOOL{return LastOperation==3 && [LastIdentifier isEqual:@"auth-tab"];}),@"extension receives the redirect address and its sign-in tab closes");
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-auth-start');");
    Until(8,^BOOL{return manager.authFlows.count==1;});
    Sync(manager,Snapshot(window,web,page,@"tab",YES));
    Check(Until(8,^BOOL{auth=AsyncEval(optionsWeb,@"return await browser.runtime.sendMessage('regression-auth-result');");return [auth isKindOfClass:NSDictionary.class];}) && [auth[@"failure"] containsString:@"did not approve"] && !manager.authFlows.count,@"closing the sign-in tab reports Chromium's cancellation through runtime.lastError");
    OpenWindow=nil;
    journal=[NSString stringWithContentsOfFile:[manager.diagnostics pathForExtension:identifier] encoding:NSUTF8StringEncoding error:nil];
    Check([journal containsString:@"\"identity\""] && ![journal containsString:@"fixture-code"],@"sign-in is journaled without its redirect address");
    id created=AsyncEval(optionsWeb,@"try { return (await browser.tabs.create({url: browser.runtime.getURL('popup.html')})) == null; } catch (error) { return String(error); }");
    Check([created isEqual:@YES] && manager.pages.count==1 && !manager.pages.firstObject.visible && Until(10,^BOOL{return [Eval((WKWebView *)manager.pages.firstObject.contentView,@"typeof browser.runtime.getManifest") isEqual:@"function"];}),@"extension's own page opens in a hidden window of its own, not in a tab");
    Check([manager.pages.firstObject.title isEqual:@"Extension: Origami original compatibility fixture"],@"a window with an extension's own page says so in its title, before the extension's name");
    [manager.pages.firstObject close];
    Check(!manager.pages.count,@"closing an extension page window releases it");
    Check(Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@2})[@"error"]!=NSNull.null,@"enabled requires a real JSON boolean");
    // Two installed identities share a browser data store but never extension storage.
    NSString *secondID=@"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    NSURL *secondCandidate=[manager.staging URLByAppendingPathComponent:@"second-fixture" isDirectory:YES]; [NSFileManager.defaultManager copyItemAtURL:fixture toURL:secondCandidate error:nil]; prepared=NO;
    [manager acceptDirectory:secondCandidate identifier:secondID metadata:@{@"permissions":@[@"storage",@"tabs",@"activeTab",@"contextMenus",@"sidePanel",@"declarativeNetRequest"],@"grantableHostPermissions":@[@"http://127.0.0.1/*"],@"warnings":@[]} completion:^(NSError *failure){error=failure;prepared=YES;}];
    Until(15,^BOOL{return prepared;});
    Check(Request(manager,@"extensions.install",@{@"token":manager.pending[@"token"] ?: @""})[@"error"]==NSNull.null,@"second independent extension identity installs");
    toolbar.frame=NSMakeRect(82,0,[toolbar desiredWidth],40);
    [toolbar refresh];
    NSUInteger visibleActions=0;
    for (NSButton *button in toolbar.buttons.allValues) if (!button.hidden) visibleActions++;
    Check(visibleActions==2,@"wide header displays both loaded extension actions");
    toolbar.frame=NSMakeRect(82,0,70,40);
    visibleActions=0;
    for (NSButton *button in toolbar.buttons.allValues) if (!button.hidden) {
        visibleActions++;
        Check(NSMaxX(button.frame)<=NSMinX(toolbar.more.frame),@"visible extension action stays before the menu");
    }
    Check(visibleActions==1 && toolbar.actions.count==2 && !toolbar.more.hidden && NSMaxX(toolbar.glass.frame)<=NSWidth(toolbar.bounds) && toolbar.clipsToBounds,
        @"bounded sidebar header hides overflow while retaining every action in the extension menu source");
    toolbar.frame=NSMakeRect(82,0,[toolbar desiredWidth],40);
    Check(![entry.context hasPermission:WKWebExtensionPermissionUnlimitedStorage] && ![manager.entries[secondID].context hasPermission:WKWebExtensionPermissionUnlimitedStorage],@"independent storage permissions do not acquire unlimited quota");
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;}); popup=manager.popupAction.popupWebView;
    Until(10,^BOOL{return [Eval(popup,@"typeof browser") isEqual:@"object"];});
    Check([AsyncEval(popup,@"await browser.storage.local.set({isolation:'first-only'}); return await browser.runtime.sendMessage('regression-isolation');") isEqual:@"first-only"],@"first popup and worker share their extension storage");
    BREEntry *second=manager.entries[secondID]; [manager performEntry:second window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;}); popup=manager.popupAction.popupWebView;
    Until(10,^BOOL{return [Eval(popup,@"typeof browser") isEqual:@"object"];});
    Check([AsyncEval(popup,@"await browser.storage.local.set({isolation:'second-only'}); return await browser.runtime.sendMessage('regression-isolation');") isEqual:@"second-only"],@"second popup and worker share only second extension storage");
    Check(![second.context hasPermission:WKWebExtensionPermissionCookies] && [Eval(popup,@"typeof browser.cookies") isEqual:@"undefined"] && ![AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-cookies');")[@"available"] boolValue],@"manifest cookie request without a reviewed grant stays unavailable in popup and worker");
    Check([AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-unreviewed');") containsString:@"not granted"] && [AsyncEval(popup,@"return await new Promise(resolve => { const port=chrome.runtime.connectNative('org.libred.origami.extensions'); port.onDisconnect.addListener(() => resolve(String(port.error?.message))); });") containsString:@"host not found"],@"compatibility API in the manifest stays refused without a reviewed grant, and so does the channel that carries a captured tab");
    // As if its review had been done by an Origami that could not give cookies yet.
    second.metadata[@"permissions"]=[second.metadata[@"permissions"] arrayByAddingObject:WKWebExtensionPermissionCookies];
    Check([BRNewPermissions(second.metadata) isEqual:@[WKWebExtensionPermissionCookies]] && Request(manager,@"extensions.allowPermissions",@{@"id":secondID})[@"error"]==NSNull.null,@"a permission that became available waits and can be allowed while the extension runs");
    // The worker's cookie checks go on to sites this extension has no access to,
    // so getting past "the API is missing" is what shows that it has the API.
    Check(Until(5,^BOOL{return [Eval(popup,@"typeof browser.cookies") isEqual:@"object"];}) && [AsyncEval(popup,@"try { const reply=await browser.runtime.sendMessage('regression-cookies'); return reply?.available===false ? 'missing' : 'present'; } catch { return 'present'; }") isEqual:@"present"],@"an allowed permission reaches the extension's open popup and its worker without a restart");
    [manager performEntry:entry window:manager.orderedWindows.firstObject anchor:toolbar];
    Until(10,^BOOL{return manager.popupAction.popupWebView!=nil;}); popup=manager.popupAction.popupWebView;
    Until(10,^BOOL{return [Eval(popup,@"typeof browser") isEqual:@"object"];});
    id preserved=AsyncEval(popup,@"return await browser.runtime.sendMessage('regression-isolation');");
    if (![preserved isEqual:@"first-only"]) fprintf(stderr,"first storage after second extension: %s\n",[preserved description].UTF8String);
    Check([preserved isEqual:@"first-only"],@"second extension cannot overwrite first extension storage");
    Check(Request(manager,@"extensions.remove",@{@"id":secondID})[@"error"]==NSNull.null,@"second extension cleanup");
    NSString *baseURL=entry.context.baseURL.absoluteString; NSString *storageID=manager.storageID.UUIDString;
    Check(Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@NO})[@"error"]==NSNull.null && !entry.context && !manager.options[identifier] && !manager.captures.count && !manager.captureWatch,@"disable unloads code, closes options and ends the extension's capture");
    Check(!origami_extensions_allows_subframe(handle,(__bridge void *)web,(__bridge void *)extensionFrameURL),@"extension iframe policy rejects unloaded extension identities");
    NSDictionary *reenabled=Request(manager,@"extensions.setEnabled",@{@"id":identifier,@"enabled":@YES});
    Check(reenabled[@"error"]==NSNull.null && !entry.context.loaded && entry.enabled,@"re-enable schedules context restoration for a fresh browser controller");
    [web stopLoading]; web=nil; window.contentView=[NSView new]; Sync(manager,@[]);
    origami_extensions_destroy(handle); manager=nil;
    handle=origami_extensions_create((__bridge void *)profile,(__bridge void *)store,NULL,Navigate); manager=(__bridge BREManager *)handle;
    Check(Until(15,^BOOL{return manager.entries[identifier].context.loaded;}),@"enabled registry reloads installed package");
    Check([manager.storageID.UUIDString isEqual:storageID] && [manager.entries[identifier].context.baseURL.absoluteString isEqual:baseURL],@"controller and extension identity persist across restart");
    Check(Request(manager,@"extensions.remove",@{@"id":identifier})[@"error"]==NSNull.null && !manager.entries[identifier] && ![NSFileManager.defaultManager fileExistsAtPath:[manager.packages URLByAppendingPathComponent:identifier].path],@"remove unloads, deletes registry/package and storage");
    // In-flight parse completion remains exactly once after manager teardown.
    NSURL *late=[manager.staging URLByAppendingPathComponent:@"late" isDirectory:YES]; [NSFileManager.defaultManager copyItemAtURL:fixture toURL:late error:nil]; prepared=NO;
    [manager acceptDirectory:late identifier:identifier metadata:@{@"permissions":@[],@"grantableHostPermissions":@[],@"warnings":@[]} completion:^(NSError *failure){prepared=YES;}];
    origami_extensions_destroy(handle); manager=nil;
    Check(Until(10,^BOOL{return prepared;}) && ![NSFileManager.defaultManager fileExistsAtPath:late.path],@"teardown cancels and cleans asynchronous preparation");
    handle=origami_extensions_create((__bridge void *)profile,(__bridge void *)store,NULL,Navigate); manager=(__bridge BREManager *)handle;
    late=[manager.staging URLByAppendingPathComponent:@"reply" isDirectory:YES]; [NSFileManager.defaultManager copyItemAtURL:fixture toURL:late error:nil]; prepared=NO;
    [manager acceptDirectory:late identifier:identifier metadata:@{@"permissions":@[],@"grantableHostPermissions":@[],@"warnings":@[]} completion:^(NSError *failure){prepared=YES;}];
    Until(10,^BOOL{return prepared;});
    NSMutableDictionary *inflight=[@{@"count":@0} mutableCopy]; NSDictionary *installParams=@{@"token":manager.pending[@"token"] ?: @""};
    origami_extensions_request(handle,(__bridge void *)@"extensions.install",(__bridge void *)installParams,(__bridge void *)inflight,Reply);
    origami_extensions_destroy(handle); manager=nil;
    Until(.5,^BOOL{return NO;});
    Check([inflight[@"count"] intValue]==1 && inflight[@"error"]!=NSNull.null,@"destroy completes an in-flight install reply exactly once");
    Check(!window.visible,@"all integration windows remained hidden");
    TestDiagnostics(profile);
    TestSavedAddress(profile,fixture);
    TestNewPermissions(profile,fixture);
    TestHostGrantRestoration(profile,fixture);
    finishLifecycle();
    [window close]; fprintf(stdout,"%lu checks, %lu failures\n",(unsigned long)Checks,(unsigned long)Failures); return Failures ? 1 : 0;
} }
