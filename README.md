# Broder

A macOS browser written in Zig, using AppKit for native UI, WebKit for web
content by default, and SQLite for profile storage and history filtering. An
[optional Ladybird engine](integrations/ladybird/README.md) uses the same native
tabs through a [Zig engine interface](src/engine/README.md). Small
Objective-C bridges handle blocks and native event ownership. The build does
not use Swift, SwiftUI, a shell bundling script, or image conversion tools.

Requires macOS 15 or newer, Apple's Command Line Tools, and **Zig 0.17.0**.
Python 3 is used by development tests and the optional Ladybird build. This toolchain names optimization
modes `debug`, `safe`, `fast`, and `small`.

## Build and install

Run from the repository root:

```sh
zig build install                      # build/sign/install production Broder.app
zig build                              # same as install (default step)
zig build install -Dstrip=true          # production build without debug information
zig build bundle                       # build cached signed app; do not install
zig build exe                          # just zig-out/bin/broder
zig build check                        # semantic checks without code generation
zig build run                          # install and open Broder.app
zig build test --summary all            # hidden native tests + API/installer tests
```

All steps default to production optimization (`fast`). Debug information is
retained unless `-Dstrip=true` is supplied. Use `-Doptimize=debug` for development
or runtime safety checks while testing:

```sh
zig build run -Doptimize=debug
zig build test -Doptimize=debug --summary all
zig build check -Doptimize=debug --watch -fincremental
```

The watch command checks semantics without launching windows. Use Zig directly;
there is no Makefile wrapper.

The normal install location is **`~/Applications/Broder.app`**, with bundle ID
**`org.libred.broder`**, the original icon, and HTTP/HTTPS URL registration.
Installing does not launch or restart the application. Rebuilding atomically
replaces the bundle and leaves any running executable's mapped bytes intact.

```sh
zig build -Dbundle-dir=/tmp/Broder.app -Dsign-identity=-
```

`BRODER_BUNDLE_DIRECTORY` and `SIGN_IDENTITY` are also supported. Explicit
build options take precedence. Signing defaults to the existing `kbdcmd-dev`
identity when available, otherwise ad hoc. Local credential-store provisioning
is not supported by this implementation.

## Declarative app artifact

`build.zig` defines the app, SDK/framework configuration, tests, and installation.
It declares the bundle file tree and exports the signed output as the named lazy
path **`Broder.app`**:

```text
executable + Info.plist + AppIcon.icns + Unicode license
                   ↓ WriteFiles
             unsigned bundle tree
                   + entitlements + signing identity
                   ↓ cached signing step
             Broder.app artifact
                   ↓ atomic publication
         ~/Applications/Broder.app
```

Zig caches assembly and signing using their declared inputs. An unchanged
`zig build bundle` reuses the signed directory in `.zig-cache`. Installation is
separate because the destination can change outside the build cache; it copies
and verifies the signed artifact before an atomic exchange. The tiny Zig tool
in `build/package.zig` performs signing and publication without shell scripts.
It is a separate executable so Zig can cache its signed directory output; the
build graph stays entirely in `build.zig`.

`resources/AppIcon.icns` is the checked-in final icon. Asset generation happens
outside the build; neither `sips` nor `iconutil` runs during compilation or
packaging. Other build steps/packages can consume the `Broder.app` named path.

## Profile and implementation

Broder uses the existing **`~/Library/Application Support/Broder/Broder.sqlite`**
and WebKit's default persistent website data store. `BRODER_PROFILE_DIRECTORY`
selects an alternate profile. The former `Broder Zig` development profile is
left alone. Older schemas migrate to version 7 without changing existing
persisted rows. Version 6 adds tab source tracking; version 7 adds recently
closed window snapshots and orders them with closed tabs.

The palette reuses native rows and controls during filtering. SQLite filters
history through a pure Zig Unicode matcher with SIMD fast paths; no FTS index
or normalized history copy is stored. Tabs update changed properties and reuse
a bounded memory favicon cache. Known site icons appear immediately in new tabs
and stay visible while loading; private sessions keep separate caches. Hovering
replaces a favicon with the close button. All tabs share an equal width, capped
at 234 points, and shrink to fit the window with New Tab always reachable.
Crowded tabs show just their favicon; the full title stays available in the
tooltip and accessibility label. Loading pages show the favicon inside a rotating
circle. A transparent corner mask keeps square icons clear of the spinner
without shrinking them. On completion, the circle fades, then the favicon pops
from the circle's center to full size. New tabs expand from their icon slot,
shift their neighbors, and reveal their title from left to right. These
transitions respect Reduce Motion. The
typed UI API checks properties and handlers at compile time.

**New Tab** (`⌘T` or the plus button) immediately creates and selects a tab.
Its native command palette sits directly on the window glass, in the same
position as the palette over a web page. Empty tabs have no WebView; opening an
address creates one in that same tab. Search drafts follow native tabs when
switching or moving between windows. Escape clears the draft while keeping the
embedded palette visible. On web pages, Escape still dismisses the overlay.
**Reopen Last Closed** (`⇧⌘T`) restores the most recently closed tab or window.
The File menu and command palette also offer separate commands for each.
Ambiguous input such as `immiseration.`, `3.14`, or an email address searches the
web. Domains, IP addresses, `localhost`, and explicit URLs open directly. Prefix
input with `? ` to force a web search (for example, `? example.com`), or use
`http://` / `https://` to explicitly navigate to an unusual hostname.
Both palettes use frosted Liquid Glass on macOS 26, with native blur on older
systems. A slim scrollbar has a dedicated gutter beside the results.
The window shell and capsule-shaped tabs share the glass finish, with a stronger
selected tab and subdued inactive tabs. Their sizing, spacing, and hit targets stay the same.

Links opened in new tabs follow their source tab and earlier links opened from
it, in opening order. The strip adjusts every tab's width after insertion.
**Next Tab** is `⌘⇧]` or `⌃Tab`; **Previous Tab** is `⌘⇧[` or
`⌃⇧Tab`. Both wrap around the tab list.

Drag a tab within or between windows without reloading its page. The tab
strip slides neighboring tabs into their new positions as the pointer enters
their bounds, then settles the dragged tab into its slot on release. Hovering
shows a contents preview without a title; a web page's drag image uses that same
preview outside a tab strip and switches back to a tab image inside either
window's strip. Built-in pages keep their tab image throughout the drag. Each image
keeps its size during the drag. Drop targets follow the current fitted tab
widths. Release outside all tab strips to open a new window;
press Escape to cancel. A one-tab source window disappears as the drag leaves
it and stays hidden for the rest of the drag. It closes after a successful move
and returns on cancellation. Tab order is saved automatically. Private tabs move
only between windows sharing their
private browsing session.

Drop files from Finder onto the tab strip to open them at a specific position.
Files appear as tab-shaped previews during the drag; multiple files open as
adjacent tabs in their drag order, with the first selected. Pages load directly
from `file://` URLs, with access to their containing folder for relative assets.
Directories and missing or unreadable files are skipped. Formats WebKit cannot
display show an explanation instead of downloading a duplicate. Drop files onto
a website's upload target or file input to send them to that page. WebKit supplies
native drag events and file access; unhandled page drops do not navigate away.
Website file inputs open a native macOS picker attached to their browser window,
including multiple-file and folder uploads, with native file-type filters from
the input's `accept` hints. Changing tabs or closing/navigating
the page cancels an unfinished picker.
Pages opened by `window.open()` can close their own tab with `window.close()`,
including after moving to another window.

Page context menus start with Back and Forward, disabled when unavailable.
Link menus contain Open Link in New Tab and Open Link in New Window. Targeting
an image, video, or audio adds Copy Image URL, Copy Video URL, or Copy Audio URL,
including media inside links. Use
**Develop → Show Web Inspector** (`⌥⌘I`) or a non-link menu's **Inspect Element**
to inspect a page in WebKit's separate inspector window. The inspector's Open in
New Window action opens resources in Broder, using the inspected page's browsing
session.

Pinch the trackpad to magnify around the gesture location, or hold **⌘** while
scrolling a mouse wheel or trackpad to magnify around the pointer. Magnification
ranges from 100% to 300% and stays local to the page. Ordinary scrolling still
scrolls. **⌘+ / ⌘−** changes the saved website zoom; **⌘0** resets both website
zoom and the current page's magnification.

## Website permissions

Settings provides Ask, Allow, and Block defaults and per-site overrides for
location, camera, and microphone. Requests use Broder's permission dialog;
Allow and Block save the site's decision, while Not Now dismisses only that
request. Navigating, switching tabs, or closing the page cancels an unfinished
prompt. Private windows keep these decisions in their temporary profile.

Websites can check these permissions with `navigator.permissions.query()`.
WebKit may report `prompt` before a feature has been requested, to limit
fingerprinting. macOS access is still required independently of a site's saved
Allow decision and can be managed in Privacy & Security.

Broder registers a Core Location provider for each WebKit process pool on
macOS. After website approval, it requests system authorization when needed
and forwards location updates and failures to WebKit. High accuracy requests
use Core Location's best accuracy; updates stop when the last page stops
requesting them. Disabled services and system denial produce an error instead
of leaving the page waiting for coordinates.

## Downloads

Starting a download opens the Downloads page in that window, or focuses its
existing Downloads tab. It shows live progress and received/total sizes, with
Cancel and Retry actions. Completed files can be opened or shown in Finder;
Clear Finished removes their records while keeping files on disk. You can also
open Downloads from the command palette or with `⌥⌘L`.

Server attachments and JavaScript downloads, including generated blob and data
URLs, save to Downloads by default. Choose another folder in Settings. Files with
the same name get a numbered suffix instead of replacing an existing file.
The download button in the PDF viewer's bottom overlay saves the displayed
document through the Downloads manager.

## Phone passkeys

Broder supports QR-based FIDO hybrid authentication and registration using a
nearby phone. Scan the QR code with the phone's camera, leave Bluetooth on on
both devices, and approve the request on the phone. Each request uses a fresh
QR code; Broder does not save credentials or phone pairing secrets.

The Zig protocol implementation handles CBOR, caBLE v2 advertisements, the
Noise handshake, encrypted CTAP messages, account selection, PRF and largeBlob
extensions. CoreBluetooth discovers the phone. Foundation's
`URLSessionWebSocketTask` handles the tunnel's asynchronous DNS, TLS and network
I/O; this does not depend on Zig's `std.Io` networking backend. Native callbacks
are delivered on the main queue, without blocking it while waiting for I/O.

WebKit validates website origins and RP IDs and constructs native JavaScript
credentials. The integration uses the former Swift app's runtime-checked
AuthenticationServices integration. Request interception, routing, cancellation
and session teardown live in Zig; Settings reports when the current macOS version
is unsupported. Local Mac credential-store provisioning and physical security
keys are not part of this phone flow. Conditional autofill probes do not open
dialogs or start Bluetooth. Cancellation, navigation, tab changes, and window
closure release the session; explicit requests expire after two minutes.

Full parity with the former Swift app is **not established** for other features.

## Private windows

**File → New Private Window** (`⇧⌘N`) opens a purple window with fresh,
nonpersistent WebKit storage and an in-memory SQLite database. Regular windows
continue using the existing shared profile. Private tabs, history, permissions,
site zoom, download records, and favicon caches stay out of that profile.

History, search, and reopening closed tabs or windows work within private
storage while a related private window remains open.
Links, pop-ups, and windows created from a private window inherit its mode and
storage; moving a tab preserves its live page and login. Independently opening
another **New Private Window** creates separate storage. Related private windows
can find each other's tabs, just as regular windows do; other window groups
cannot see them.

Closing the last related private window releases its database, website storage,
cache, and download manager, and cancels outstanding downloads and icon requests.
Closing a parent first does not disrupt its children. Private windows are never
restored after restarting. Files already downloaded remain on disk. EasyList
installation and its enable/disable setting remain application-wide preferences.

## Testing without desktop interruptions

Tests use real hidden AppKit windows, process-local hit-tested clicks and
keyboard events, and native bitmap screenshots. They do not move the pointer
or activate the application. `zig build test` never installs the normal app.

```sh
zig build test -Dsnapshot=/tmp/broder.png --summary all
zig build test -Doptimize=safe --summary all
zig build test -Doptimize=debug -Dtest-filter=FIDO --summary all
zig build test -Doptimize=fast -Dstrip=true --summary all
zig build test -Dpalette-benchmark=true -Doptimize=fast -Dstrip=true
```

See [TESTING.md](TESTING.md) for coverage, limitations, and the explicit visible
mode. Benchmark output identifies hidden versus visible presentation; view
update timings are not input-to-screen latency.

FIDO tests use the preserved independently generated protocol vectors, malformed
and tampered messages, a local WebSocket fixture, and hidden native WebKit views.
They do not scan Bluetooth or authenticate a real account. A real phone scan is
still required to verify hardware interoperability.
