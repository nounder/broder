# Browser engines

`Engine` is a context pointer and a vtable, like `std.Io`. `Engine.Page` is the
same shape for one owning page handle. Broder's tab lifecycle depends on these
interfaces rather than an engine enum or a common Objective-C superclass.

```zig
var backend = WebKit{ .delegate = delegate };
const engine = backend.engine(); // Or: ladybird.engine(), test_backend.engine().
const page = try engine.create(.{ .events = .{ .emit = onPageEvent } });
defer page.deinit();

try page.load("https://example.com");
page.go(.back);
try page.reload(.normal);
page.setZoom(1.25);
const state = page.state();
```

The application composition root chooses the implementation once at startup.
Page operations use its vtable. `capabilities()` controls available UI actions;
optional operations default to `error.Unsupported`, with safe no-ops for native
focus and gesture hooks. A test implementation can provide a plain NSView and deterministic
state without loading a browser engine.

## Ownership and callbacks

- An engine context must outlive every page and private storage group it creates.
- Page handles own their backend state. Copying a handle does not retain it;
  moving a tab moves the handle and closes it exactly once.
- The native view is borrowed from the page. AppKit may attach, resize, hide and
  focus it; all page operations go through `Page`.
- Every method and event runs on the UI thread. Creation must defer events until
  it returns; the caller must register the page before pumping the event loop.
- State/event strings are borrowed until the next engine operation or callback.
  JavaScript evaluation returns UTF-8 JSON borrowed only during completion.
- Destroying a page revokes queued page events before releasing native state.
  Async request completions still run exactly once, including cancellation.
  Their contexts must not depend on a live page.
- Private storage groups are owned by the engine that created them and must
  outlive their pages. `Storage.deinit()` dispatches to its original owner;
  creating a page with another engine’s storage returns `error.InvalidStorage`.

`WebKit.zig` owns WKWebView creation, observation tokens, navigation commands,
JavaScript conversion, native zoom, passkey teardown and inspector integration.
WebKit's existing delegate policy callbacks remain in `app.zig`; navigation
callbacks are translated to engine events. WebKit-only settings updates are
explicit extensions guarded by `WebKit.owns(page)`.

`Ladybird.zig` loads the versioned C adapter and translates its callbacks to the
same events. Its C++ bridge lives under `integrations/ladybird`; the rest of
Broder never includes Ladybird headers or sends WKWebView selectors to its view.

Run the backend boundary and lifecycle tests with:

```sh
zig build test -Doptimize=debug -Dtest-filter=Engine
```

The normal native suite continues to test WebKit behavior. Ladybird needs its
separate upstream build before rendering can be exercised.
