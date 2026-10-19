// Native embedding adapter for the revision in revision.txt. Ladybird owns DOM,
// rendering, input and networking; Broder owns windows, tabs and profile history.
#include "broder_ladybird.h"
#include <AK/ByteString.h>
#include <AK/LexicalPath.h>
#include <Application/EventLoopImplementationMacOS.h>
#include <Interface/LadybirdWebView.h>
#include <LibCore/EventLoop.h>
#include <LibURL/Parser.h>
#include <LibWebView/Application.h>
#include <LibWebView/Menu.h>
#include <LibWebView/ViewImplementation.h>
#include <Utilities/Conversions.h>
#import <Cocoa/Cocoa.h>
#include <cstdio>
#include <cstring>

@interface BroderLadybirdFind : NSObject
@property(nonatomic, copy) NSString *text;
@property(nonatomic) BOOL backwards;
@property(nonatomic) BOOL selectPreviousAfterQuery;
@property(nonatomic) void *context;
@property(nonatomic) broder_lb_find_done done;
@end
@implementation BroderLadybirdFind
@end

@interface BroderLadybirdPage : NSObject <LadybirdWebViewObserver>
@property(nonatomic, strong) LadybirdWebView *web;
@property(nonatomic, copy) NSString *url;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *findText;
@property(nonatomic) void *context;
@property(nonatomic) broder_lb_event event;
@property(nonatomic, strong) BroderLadybirdFind *currentFind;
@property(nonatomic, strong) NSMutableArray<BroderLadybirdFind *> *findQueue;
@property(nonatomic) BOOL fullscreen;
- (void)emit:(unsigned)kind url:(NSString *)url activate:(BOOL)activate newWindow:(BOOL)newWindow;
- (void)cancelFind;
- (void)startNextFind;
@end

static __weak BroderLadybirdPage *active_page;
static NSHashTable<BroderLadybirdPage *> *pages;
static BroderLadybirdPage *current_page()
{
    NSWindow *window = NSApp.keyWindow;
    if (window) {
        for (BroderLadybirdPage *page in pages)
            if (page.web.window == window && !page.web.hidden) return page;
        return nil;
    }
    return active_page; // Hidden native integration tests have no key window.
}

class BroderLadybirdApplication final : public WebView::Application {
public:
    explicit BroderLadybirdApplication(char const *runtime)
        : WebView::Application(LexicalPath::dirname(StringView { runtime, strlen(runtime) })) { }

    ErrorOr<void> start(char const *profile)
    {
        m_args.append("broder-ladybird");
        m_args.append("--profile-path");
        m_args.append(profile);
        for (auto& arg : m_args) {
            m_argv.append(const_cast<char *>(arg.characters()));
            m_strings.append(arg.view());
        }
        return initialize({ static_cast<int>(m_argv.size()), m_argv.data(), m_strings.span() });
    }

    virtual Optional<WebView::ViewImplementation&> active_web_view() const override
    {
        BroderLadybirdPage *page = current_page();
        if (page.web) return [page.web view];
        return {};
    }
    virtual void open_url_in_new_tab(URL::URL const& url, Web::HTML::ActivateTab activate) const override
    {
        [current_page() emit:BRODER_LB_OPEN_URL url:Ladybird::string_to_ns_string(url.serialize())
                 activate:activate == Web::HTML::ActivateTab::Yes newWindow:NO];
    }
    virtual void open_url_in_new_window(URL::URL const& url, WebView::IsPrivate mode) override
    {
        // Broder's independent private storage groups are not exposed by this
        // pinned frontend. Never turn a private request into a regular one.
        if (mode == WebView::IsPrivate::Yes) return;
        [current_page() emit:BRODER_LB_OPEN_URL url:Ladybird::string_to_ns_string(url.serialize()) activate:YES newWindow:YES];
    }
    virtual Utf16String clipboard_text(ClipboardType) const override
    {
        return Ladybird::ns_string_to_utf16_string([NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @"");
    }
    virtual void set_clipboard_text(String text, ClipboardType) override
    {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:Ladybird::string_to_ns_string(text) forType:NSPasteboardTypeString];
    }
private:
    virtual bool should_coordinate_browser_process() const override { return false; }
    virtual Core::EventLoop& create_platform_event_loop() override
    {
        Core::EventLoopManager::install(*new Ladybird::EventLoopManagerMacOS);
        auto& loop = WebView::Application::create_platform_event_loop();
        static_cast<Ladybird::EventLoopImplementationMacOS&>(loop.impl()).set_main_loop();
        return loop;
    }
    Vector<ByteString> m_args;
    Vector<char *> m_argv;
    Vector<StringView> m_strings;
};

@implementation BroderLadybirdPage
- (void)emit:(unsigned)kind url:(NSString *)url activate:(BOOL)activate newWindow:(BOOL)newWindow
{
    // Never let an event destroy a page on a LibWebView callback's stack. The
    // queued block retains the controller; destroy revokes event/context first.
    NSString *address = [url copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.event) self.event(self.context, kind, address.UTF8String, activate, newWindow);
    });
}
- (void)cancelFind
{
    NSMutableArray *requests = [self.findQueue mutableCopy];
    if (self.currentFind) [requests insertObject:self.currentFind atIndex:0];
    self.currentFind = nil;
    [self.findQueue removeAllObjects];
    for (BroderLadybirdFind *request in requests) request.done(request.context, false);
}
- (void)startNextFind
{
    if (self.currentFind || !self.findQueue.count || !self.web) return;
    BroderLadybirdFind *request = self.findQueue.firstObject;
    [self.findQueue removeObjectAtIndex:0];
    self.currentFind = request;
    if ([self.findText isEqualToString:request.text]) {
        if (request.backwards) [self.web findInPagePreviousMatch];
        else [self.web findInPageNextMatch];
    } else {
        self.findText = request.text;
        request.selectPreviousAfterQuery = request.backwards;
        [self.web findInPage:request.text caseSensitivity:CaseSensitivity::CaseInsensitive];
    }
}
- (String const&)onCreateNewTab:(Optional<URL::URL> const&)url activateTab:(Web::HTML::ActivateTab)activate
{
    if (url.has_value())
        [self emit:BRODER_LB_OPEN_URL url:Ladybird::string_to_ns_string(url->serialize()) activate:activate == Web::HTML::ActivateTab::Yes newWindow:NO];
    // Script-created browsing contexts require synchronous opener adoption.
    // They are intentionally unsupported, rather than severing window.opener.
    static String empty;
    return empty;
}
- (String const&)onCreateChildTab:(Optional<URL::URL> const&)url
                    activateTab:(Web::HTML::ActivateTab)activate
                    pageProcess:(WebView::WebContentClient&)process pageIndex:(Compositing::PageId)index
{
    (void)process; (void)index;
    return [self onCreateNewTab:url activateTab:activate];
}
- (void)onLoadStart { self.findText = nil; [self cancelFind]; [self emit:BRODER_LB_NAVIGATION_STARTED url:nil activate:NO newWindow:NO]; }
- (void)onLoadFinish { [self emit:BRODER_LB_NAVIGATION_FINISHED url:nil activate:NO newWindow:NO]; [self emit:BRODER_LB_CHANGED url:nil activate:NO newWindow:NO]; }
- (void)onURLChange:(URL::URL const&)url
{
    self.url = Ladybird::string_to_ns_string(url.serialize());
    [self emit:BRODER_LB_CHANGED url:nil activate:NO newWindow:NO];
}
- (void)onTitleChange:(Utf16String const&)title
{
    self.title = Ladybird::utf16_string_to_ns_string(title);
    [self emit:BRODER_LB_CHANGED url:nil activate:NO newWindow:NO];
}
- (void)onFaviconChange:(Optional<Gfx::Bitmap const&>)bitmap { (void)bitmap; }
- (void)onAudioPlayStateChange:(Web::HTML::AudioPlayState)state { (void)state; }
- (void)onEnterFullscreenWindow
{
    // The upstream frontend assumes a separate NSWindow per tab. Reject its
    // window fullscreen request until Broder provides an appropriate host.
    [self.web handleExitFullScreen];
}
- (void)onExitFullscreenWindow { self.fullscreen = NO; [self emit:BRODER_LB_FULLSCREEN_CHANGED url:nil activate:NO newWindow:NO]; }
- (void)onFindInPageResult:(size_t)index totalMatchCount:(Optional<size_t> const&)total
{
    BroderLadybirdFind *request = self.currentFind;
    BOOL found = total.has_value() ? *total > 0 : index > 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!request || self.currentFind != request) return;
        if (found && request.selectPreviousAfterQuery) {
            request.selectPreviousAfterQuery = NO;
            [self.web findInPagePreviousMatch];
            return;
        }
        self.currentFind = nil;
        request.done(request.context, found);
        [self startNextFind];
    });
}
@end

static bool initialize(char const *runtime, char const *profile, char *error, size_t size)
{
    NSCAssert(NSThread.isMainThread, @"Ladybird must initialize on the main thread");
    static BroderLadybirdApplication *application;
    if (application) return true;
    NSString *executable = [NSString stringWithUTF8String:runtime];
    NSString *directory = executable.stringByDeletingLastPathComponent;
    for (NSString *helper in @[@"WebContent", @"RequestServer", @"ImageDecoder", @"Compositor"]) {
        if (![NSFileManager.defaultManager isExecutableFileAtPath:[directory stringByAppendingPathComponent:helper]]) {
            snprintf(error, size, "Missing Ladybird helper: %s/%s", directory.UTF8String, helper.UTF8String);
            return false;
        }
    }
    NSString *resources = [[directory stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Resources"];
    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:resources isDirectory:&isDirectory] || !isDirectory) {
        snprintf(error, size, "Missing Ladybird resources: %s", resources.UTF8String);
        return false;
    }
    static bool attempted = false;
    if (attempted) {
        snprintf(error, size, "Ladybird initialization previously failed; restart Broder to retry");
        return false;
    }
    attempted = true;
    // Process lifetime: LibCore's event loop manager and helper-process callbacks
    // must remain alive until AppKit exits. The dylib must never be dlclosed.
    auto *candidate = new BroderLadybirdApplication(runtime);
    if (auto result = candidate->start(profile); result.is_error()) {
        auto message = ByteString::formatted("{}", result.error());
        snprintf(error, size, "%s", message.characters());
        return false;
    }
    application = candidate;
    pages = [NSHashTable weakObjectsHashTable];
    return true;
}
static void *create(void *context, broder_lb_event event)
{
    BroderLadybirdPage *page = [BroderLadybirdPage new];
    page.url = @"";
    page.title = @"";
    page.findQueue = [NSMutableArray array];
    page.web = [[LadybirdWebView alloc] init:page isPrivate:WebView::IsPrivate::No];
    page.web.wantsLayer = YES;
    page.context = context;
    page.event = event;
    [pages addObject:page];
    __weak BroderLadybirdPage *weakPage = page;
    [page.web view].on_close = [weakPage] {
        [weakPage emit:BRODER_LB_CLOSE_REQUESTED url:nil activate:NO newWindow:NO];
    };
    return (__bridge_retained void *)page;
}
static void destroy(void *value)
{
    BroderLadybirdPage *page = (__bridge_transfer BroderLadybirdPage *)value;
    [pages removeObject:page];
    page.event = nullptr;
    page.context = nullptr;
    [page cancelFind];
    if (active_page == page) active_page = nil;
    [page.web view].stop_loading();
    [page.web view].force_close();
    [page.web removeFromSuperview];
    page.web = nil;
}
static void *native_view(void *value) { return (__bridge void *)((__bridge BroderLadybirdPage *)value).web; }
static broder_lb_state state(void *value)
{
    BroderLadybirdPage *page = (__bridge BroderLadybirdPage *)value;
    auto& view = [page.web view];
    return { page.url.UTF8String, page.title.UTF8String, view.is_loading(),
        view.navigate_back_action().enabled(), view.navigate_forward_action().enabled(),
        static_cast<bool>(page.fullscreen), view.zoom_level() };
}
static bool load(void *value, char const *address)
{
    auto url = URL::Parser::basic_parse(StringView { address, strlen(address) });
    if (!url.has_value()) return false;
    BroderLadybirdPage *page = (__bridge BroderLadybirdPage *)value;
    [page.web loadURL:*url];
    return true;
}
static void go(void *value, bool forward)
{
    [((__bridge BroderLadybirdPage *)value).web view].traverse_the_history_by_delta(forward ? 1 : -1);
}
static void reload(void *value, bool bypass_cache)
{
    // This upstream revision exposes only ordinary reload to its frontends.
    (void)bypass_cache;
    [((__bridge BroderLadybirdPage *)value).web view].reload();
}
static void stop(void *value) { [((__bridge BroderLadybirdPage *)value).web view].stop_loading(); }
static void set_zoom(void *value, double zoom) { [((__bridge BroderLadybirdPage *)value).web view].set_zoom(zoom); }
static void set_active(void *value, bool active)
{
    BroderLadybirdPage *page = (__bridge BroderLadybirdPage *)value;
    if (active) active_page = page;
    else if (active_page == page) active_page = nil;
    [page.web handleVisibility:active];
    [page.web view].set_has_system_focus(active && page.web.window.isKeyWindow);
    if (page.web.window) {
        [page.web handleDevicePixelRatioChange];
        [page.web handleDisplayRefreshRateChange];
    }
}
static void find(void *value, char const *text, bool backwards, void *context, broder_lb_find_done done)
{
    BroderLadybirdPage *page = (__bridge BroderLadybirdPage *)value;
    BroderLadybirdFind *request = [BroderLadybirdFind new];
    request.text = [NSString stringWithUTF8String:text];
    request.backwards = backwards;
    request.context = context;
    request.done = done;
    [page.findQueue addObject:request];
    [page startNextFind];
}
extern "C" __attribute__((visibility("default"))) broder_lb_api const *broder_ladybird_api()
{
    static broder_lb_api const api { BRODER_LADYBIRD_ABI, sizeof(broder_lb_api),
        initialize, create, destroy, native_view, state, load, go, reload, stop, set_zoom, set_active, find };
    return &api;
}
