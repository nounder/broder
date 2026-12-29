# Broder

> Browser I always wanted, but never had.

A macOS browser written in Zig, using AppKit for native UI, WebKit for web
content, and SQLite for profile storage and history filtering. Small
Objective-C bridges handle blocks and native event ownership. The build does
not use Swift, SwiftUI, a shell bundling script, or image conversion tools.

Requires **macOS 27 or newer**, Apple's developer tools with the macOS 27 SDK,
and **Zig 0.17.0**. The tests need nothing else, and the application has no
JavaScript package-manager dependency. This toolchain names optimization modes
`debug`, `safe`, `fast`, and `small`.

## Build and install

Run from the repository root:

```sh
zig build install                      # build/sign/install production Broder.app
zig build                              # same as install (default step)
zig build install -Dstrip=true          # production build without debug information
zig build bundle                       # build cached signed app; do not install
zig build exe                          # just zig-out/bin/broder
zig build check                        # semantic checks of the app and tests, without code generation
zig build run                          # install and open Broder.app
zig build test --summary all            # hidden native, frontend, package/runtime tests
```

All steps default to `safe`: optimized, with bounds checks and assertions kept,
so a broken invariant stops with its line instead of corrupting memory. Debug
information is retained unless `-Dstrip=true` is supplied. Use `-Doptimize=debug`
for a faster development compilation cycle:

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
executable + Info.plist + icon + Unicode license + internal-page assets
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

Settings, History and Extensions assets are declared build inputs, embedded in the executable
for deterministic loading, and copied into `Contents/Resources/internal` before
signing. Both `zig build exe` and the signed app load them offline without a local
server or a dependency on the working directory.

## Internal pages

Settings, History and Extensions open as bundled webpages at
**`broder://settings/`**, **`broder://history/`** and **`broder://extensions/`**. Open them through the menus, command palette or their
canonical addresses. The native shell retains windows, tabs, navigation, menus
and OS dialogs; Downloads still uses its native page.

Settings includes default-browser selection, phone-passkey status, zoom,
EasyList, website permissions, the download folder and profile-folder access.
Default-browser, search and EasyList controls apply across windows, including private
windows. Site permissions and zoom follow the current browsing session. The search field
at the top shows only the settings that match, by name, description, menu
choice or website, and marks the words it found. History uses
Unicode search and Load More pagination; selecting a result preserves its exact
visit identity. Internal pages do not create browsing-history records.

Settings exposes dotted-key JSON values through `settings.get()` and one write
method, `settings.patch({"zoom.default": 1.25, "permissions.camera": "block"})`.
Patches preserve omitted keys. Zig validates an owned typed patch and commits all
changes atomically before updating live views. OS actions use a separate command
enum. See the [settings contract](docs/internal-pages-contract.md) for keys, resets
and private-session scope rules. Storage remains in the existing profile database.

Each internal page has an isolated, nonpersistent WebKit configuration and a
small native request/reply bridge. Websites cannot use that bridge or open a
privileged internal page. Bundled scripts render stored titles and addresses as
text; no frontend framework or remote assets are required.

## Agent search

In **Settings → Search**, choose **DuckDuckGo** (the default), **Brave Search**, **Kagi**,
**Ecosia**, **Google**, or **Duck.ai** as the search engine. Under **Search agent**,
choose **Codex** if installed, **Duck.ai**, or **None** for the engine alone.

**Default search** starts on **Search engine**. Choose **Search agent** to put
the agent first for ordinary queries. Press Return to use the first result,
↓ then Return to use the other, or ⌘↵ to open the selected result in a
background tab. The choice applies to all windows. If the agent is unavailable
or disabled, Broder uses the engine and keeps your preference.

Private windows allow Duck.ai and exclude Codex. Duck.ai opens an ordinary
tab at `https://duck.ai/chat?q=…&bang=true&prompt=1` and sends the query as
the chat's first prompt. Choosing it as both engine and agent gives one result.

Type a shortcut at either end of a palette query, such as `!g red pandas`,
`red pandas!g`, or `red pandas !g`, then press Return to search that service. Supported shortcuts include Brave Search
(`!brave`), Kagi (`!kagi`), Ecosia (`!ecosia`), Google (`!g`), Duck.ai (`!ai`), Wikipedia
(`!w`), YouTube (`!yt`), GitHub (`!gh`), Reddit (`!r`), Amazon (`!a`) and Stack
Overflow (`!so`). Pasted shortcuts and shortcuts inside a sentence stay literal
in the palette. Backspace in an empty service search restores normal input.

The chat tab renders Markdown answers as they arrive, shows the agent's web
searches and reasoning summaries, takes follow-up questions, and can stop a
running answer (the send button, or Escape). Reloading the tab shows the same
conversation without asking again. Codex saves each conversation as one of its
own threads, so a chat tab restored after Broder restarts shows its conversation
and continues it, and the conversation is also listed in Codex itself. Chats
are not added to browsing history. Closing a chat tab, or leaving the chat for
another page, even another chat, stops an answer that is still running and
releases the conversation in Codex three seconds later, unless a tab shows it
again first.
The conversation stays saved, though Codex does not keep the unfinished answer
of a turn that was stopped.

The agent logic is JavaScript running in its own WebKit realm with no network
or file access. Zig's `std.http` exposes it to chat tabs on a loopback port and
relays requests through WebKit message handlers; the realm talks to
`codex app-server` through the same bridge. Codex runs read-only, with
approvals off, in an empty directory inside the profile. The server starts only
once an agent is chosen. Codex itself is one `codex app-server` process shared
by every chat. It starts when **Ask Agent** is highlighted in the palette
(including by default) or you open a chat tab, and stops after half an
hour without use. See [agent search](docs/agent-search.md) for the
architecture, the bridge protocol, what the port exposes and how to add another
agent. Set `BRODER_CODEX_PATH` to use a specific `codex` executable.

This is a proof of concept. Answers come from ChatGPT's Instant model (GPT-6
Sol at low reasoning effort) until you pick another model or effort from the
picker beside the chat's input. A pick applies to that chat and to chats you
open afterwards; the chats already open keep theirs. Broder leaves out your
plugins, MCP servers and the other tools an answer does not need. File and
image attachments are not supported.

## Extensions

Browse the Chrome Web Store in a regular tab, open an extension listing, then
choose **Add to Broder** in the browser toolbar. Broder downloads and verifies the
signed package, stages it without executing extension code, and opens
**`broder://extensions/`** for a permissions review. Choose **Install** to activate
it, or **Cancel** to discard it. The store page never receives Broder's privileged
internal bridge.

Installed extension action icons appear on the right side of the native toolbar.
Use the Extensions page to enable, disable or remove extensions and open their
options. Reviewed `contextMenus`/`menus` permissions allow extension entries in
website context menus. Website access is limited to regular HTTP(S) pages;
private windows, internal pages and local files are excluded. Extensions run through WebKit's
public `WKWebExtension` APIs, so Chrome compatibility is partial. Automatic
updates, native messaging and optional permission grants are not supported.

WebKit lacks several APIs that Chrome Web Store extensions call. Broder runs a
small compatibility script ahead of each extension's own code to supply them:
Chromium's install and update constants, sign-in windows
(`identity.launchWebAuthFlow`), an offscreen document, the idle state, display
information and notifications. A sign-in opens in a pop-up window that shows
the page's address, and its result returns to the extension when the page
redirects to the extension's `chromiumapp.org` address. Notifications are kept in the
extension's log and are not shown yet. An extension's own pages, such as a
welcome page, open in a window of their own, not in a tab. Tab and desktop
capture, `identity.getAuthToken` and native applications remain unavailable.

An extension you install now is served from a `chrome-extension://` address,
as in Chrome, because store extensions build such addresses themselves. One
installed earlier keeps its `webkit-extension://` address and its saved data;
remove it and add it again to move it.

Re-enabling an installed extension takes effect after restarting Broder. The
checkbox stays on with an **Enabled after restart** label; turn it off to cancel.
Options stay unavailable while activation is pending. Deferring activation avoids
the immediate WebKit reload path that repeats an install event and can cause
extensions such as Are.na to clear saved authentication. If startup is too slow
for safe restoration, Broder leaves the extension inactive, preserves its data
and asks you to restart again. Initial installation still activates after consent.

The Extensions page also shows persistent diagnostic log paths and **Show in
Finder** actions. Logs live under the active profile's `Extensions/Logs/` directory:
`runtime.jsonl` contains manager activity and `<extension-id>.jsonl` contains an
extension's events. These capture lifecycle events and WebKit-reported errors,
not every console message or network request. Extension contexts are inspectable
with Web Inspector for deeper debugging.

Dark Reader **4.9.133** passed an isolated installation, content-style and popup
smoke test. Are.na **2.14.3** passed a visible authenticated save of Example Domain
through its embedded overlay. Fireflies **7.0.1** installed without errors in a
hidden run, opened its welcome page and offscreen document, and its sign-in
window returned to the extension; signing in and capturing a meeting were not
tested. These results do not promise every feature or website works. `sidePanel`/`sidebarAction` is unavailable in the tested macOS 27.0.1
WebKit build; Are.na's overlay does not use either API. The
[compatibility report](docs/extensions-compatibility.md) records the exact package,
measured behavior and unresolved probes. See the
[modernization plan](MODERNIZATION.md) for architecture and remaining work.

## Profile and implementation

Broder uses the existing **`~/Library/Application Support/Broder/Broder.sqlite`**
and WebKit's default persistent website data store. `BRODER_PROFILE_DIRECTORY`
selects an alternate profile. The former `Broder Zig` development profile is
left alone. Older schemas migrate to version 9, preserving existing history IDs and data.
Version 6 adds tab source tracking; version 7 adds recently closed window
snapshots; version 8 adds visit origins, focus/blur events, and retained tab
opening/closing timestamps. Version 9 preserves popup window presentation across
restart and reopening a closed window.

The palette reuses native rows and controls during filtering. SQLite filters
history through a pure Zig Unicode matcher with SIMD fast paths; no FTS index
or normalized history copy is stored. Tabs update changed properties and reuse
a bounded memory favicon cache. Known site icons appear immediately in new tabs
and stay visible while loading; private sessions keep separate caches. Hovering
replaces a favicon with the close button. All tabs share an equal width, capped
at 234 points, and shrink to fit the window with New Tab always reachable.
Tabs keep their page titles when selected. Press `⌘L` to see or edit the address.
Crowded tabs hide their title, but the full title stays available in the tooltip
and accessibility label. Tabs playing audio show a speaker on the right, opposite
the favicon, including background tabs and audio from embedded frames or Web Audio. The
indicator disappears when the tab becomes silent. Closing a tab or window
explicitly disposes of its WebKit pages, stopping media and page scripts.
Loading pages show the favicon inside a rotating circle. A transparent corner
mask keeps square icons clear of the spinner without shrinking them. On
completion, the circle fades, then the favicon pops
from the circle's center to full size. New tabs expand from their icon slot,
shift their neighbors, and reveal their title from left to right. These
transitions respect Reduce Motion. The
typed UI API checks properties and handlers at compile time.

In vertical mode, right-click the sidebar header to use the selected tab's
context menu. The command palette offers **Switch to Vertical Tabs** or
**Switch to Horizontal Tabs**, according to the current layout. Drag the edge
between the sidebar and the page to resize the sidebar, from 140 to 600 points;
double-click the edge to restore the default 242. The width applies to every
window and is remembered.

**Trails** are on by default in vertical tabs. Tabs opened from another tab
appear indented beneath it. Fold the parent tab to hide its descendants.
You can turn Trails off in Settings or from the tab bar menu.

**Cut unused sidebar space** in Settings, off by default, ends the sidebar
below the last tab. The window leaves the rest of that column out, so whatever
is behind it shows there and takes the clicks. The cut follows the tabs as they
open and close, and goes away in full screen or when the tabs reach the bottom.

**New Tab** (`⌘T` or the plus button) immediately creates and selects a tab.
Its native command palette sits directly on the window glass, in the same
position as the palette over a web page. Empty tabs have no WebView; opening an
address creates one in that same tab. Search drafts follow native tabs when
switching or moving between windows. Escape clears the draft while keeping the
embedded palette visible. On web pages, Escape still dismisses the overlay.
**Reopen Last Closed** (`⇧⌘T`) restores the most recently closed tab or window.
The File menu and command palette also offer separate commands for each.
Ambiguous input such as `immiseration.`, `3.14`, or an email address uses the
default search. Domains, IP addresses, `localhost`, and explicit URLs open directly. Prefix
input with `? ` to force a search (for example, `? example.com`), or use
`http://` / `https://` to explicitly navigate to an unusual hostname.

HTTP and JavaScript redirects follow local OAuth callbacks across hosts and
ports. Top-level links and redirects to app URL schemes open the registered
macOS app with the original callback URL. Subframe navigations and download
requests cannot launch apps; internal and extension URLs keep their separate
navigation rules.

Press `⌘R` to reload the current page. For **Reload from Origin**, use
`⌃⇧R` (Ctrl+Shift+R) or `⌥⌘R`.
If an HTTP(S) destination fails to load, an error page keeps that destination
in Open Location. Reload retries the failed address, including after a redirect.

Both palettes use frosted Liquid Glass on the supported macOS versions. A slim scrollbar has a dedicated gutter beside the results.
Windows use Regular glass and 4 pt of page padding by default. A single glass
surface spans the tab bar or sidebar and all four edges of the page. At full
frost, Regular glass uses an opaque window backing. Clear glass and lower
Frost settings let the desktop show around the page frame.
**Settings → Appearance → Glass → Off**
removes the window glass and desktop blur. Tabs and palettes keep their own
glass effects. Reduce Transparency keeps the window background solid.

Under **Settings → Appearance → Page frame → Corners**, **Follow window curve**
keeps the padding even around the corners by subtracting it from the window's
radius. This is the default. **Match window radius** uses the same radius as
the window, and **Custom radius** uses the saved slider value. The page clip,
border and shadow follow the selected shape in both tab layouts.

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
Pages requesting a popup through `window.open()` open in a separate compact
native window with a read-only address and no tab strip. Tabs and popups share
the same favicon, loading indicator and audio icon. The popup displays these
alongside the address in its plain header. Only tabs use capsule, selection
and hover styling. Popups have no command palette or URL editing. Header clicks,
Open Location (`⌘L`) and Command Palette (`⌘K`) cannot open an editor.
WebKit distinguishes
explicit `popup` and legacy feature requests from ordinary new tabs, including
`noopener`, `noreferrer` and `popup=no`. Requested viewport size and screen
position are honored within the display's available area; popups remain
resizable and keep native window controls. All requested or restored popup
frames are validated before reaching AppKit: invalid numbers use safe defaults,
dimensions are bounded by a 240×160-point minimum viewport and the display's
usable area, and the entire window stays clear of the menu bar and Dock. A
display smaller than the UI minimum takes precedence. Off-screen saved frames
are fitted to a connected display when restored. Website feature flags cannot
hide the address/close controls or enter native fullscreen. New script-created
windows require WebKit's user-gesture authorization; page-load scripts cannot
open unsolicited windows. A blocked request briefly shows “Pop-up Window Blocked”
in its source tab, then leaves an Open Blocked Pop-up icon. Clicking it opens the
most recent blocked request once, including download requests. Navigating away
or closing the source tab discards that request; switching or moving the tab
preserves it. Named windows, `window.opener`,
`postMessage` and script-driven closing retain their WebKit browsing context.
Private popups share the opener's private session. Popup presentation and size
survive restart and Reopen Last Closed Window. Popups remain single-page and
tabless: New Tab (`⌘T`) and other tab-adding actions are disabled, without
forwarding them to another window. Tab and file drops and extension requests
cannot add a second page. Pages opened by `window.open()` can close their own tab or
popup with `window.close()`, including after moving to another window.

Use **File → Open File…** (`⌘O`) to open one or more local files in tabs.
**Save Page As…** (`⌘S`) captures the current page as a self-contained
`.webarchive`; **Print…** (`⌘P`) opens the macOS print panel, including Save as
PDF. Cancelling a file dialog leaves tabs and files unchanged. Open File keeps
its originating window even if another window becomes active.

The **Tabs** menu lists the current window's tabs by title, with the selected
tab checked. `⌘1`–`⌘8` select the first eight tabs and `⌘9` selects the last tab.
The **Window** menu lists live browser windows using their selected page titles,
marks private windows, and includes Minimize (`⌘M`), Full Screen (`⌃⌘F`) and
Bring All to Front. Lists refresh when opened, including after tab moves and
window closures. Window titles also follow page title and selection changes.

The Edit menu includes Redo (`⇧⌘Z`), Paste and Match Style (`⌥⇧⌘V`), and Use
Selection for Find (`⌘E`). Hide (`⌘H`), Hide Others (`⌥⌘H`) and Show All are in
the Broder menu. Open File, Save Page, Print, Full Screen and Minimize are also
available through the command palette.

Page context menus start with Back and Forward, disabled when unavailable.
Link menus contain Open Link in New Tab and Open Link in New Window. Targeting
an image, video, or audio adds Copy Image URL, Copy Video URL, or Copy Audio URL,
including media inside links. Use
**Develop → Show Web Inspector** (`⌥⌘I`) or a non-link menu's **Inspect Element**
to inspect a page in WebKit's separate inspector window. The inspector's Open in
New Window action opens resources in Broder, using the inspected page's browsing
session.

Trackpad pinches and **⌘**-scroll use one native WebKit magnification path.
Broder converts Command-wheel into native gestures, so websites such as Figma
can handle Safari's gesture events whether Mac Mouse Fix is enabled or disabled.
If the website does not cancel the gesture, WebKit magnifies around the pointer
(100% to 300%). Ordinary scrolling still scrolls.

**⌘+ / ⌘− / ⌘0** also reach the website first. Unhandled **⌘+ / ⌘−** changes
the saved website zoom; unhandled **⌘0** resets both website zoom and the current
page's magnification. Local HTML files and other documents without a website
origin zoom within their own tab, without changing saved website or default
zoom. Zoom routing uses AppKit/WebKit APIs without injecting JavaScript into
websites.

## Visit history and activity

Each committed HTTP, HTTPS, or file navigation creates a `visits` row with its
`tab_id` and optional `source_visit_id`. Opening a history result preserves that exact visit
ID as the origin, including palette results and new windows. Link origins are
captured before loading, so later changes to the opener cannot change the trail.
Reloads, back/forward, and same-document push/pop/hash navigations create visits;
`replaceState` updates the current visit. Provisional failures retain the displayed
visit. `visited_at` records commit time even for never-focused background pages.

`visit_events` stores only `focus` and `blur`, linked to the visit. Blur reasons
include tab/window switching, leaving the app, navigation, close, quit, sleep,
session inactivity, and idle timeout. Only the selected page in the foreground,
visible browser window receives focus. Native keyboard, button, scroll, drag,
and gesture input refreshes the five-minute idle deadline. Passive mouse motion,
page scripts, loading, and media playback do not. The grace period counts as
active time. A late timer records idle blur at the deadline; fresh input starts
focus again. Sleep/wake alone does not resume activity.

Events include a per-launch `session_id`, Unix `timestamp`, and `monotonic_at`
(seconds of system uptime). Derive durations by pairing focus with the next blur
for that visit/session and subtracting monotonic timestamps. Unmatched focus
is ignored. There are no stored active intervals, checkpoints, or crash recovery.
Closing a live tab retains visits and events; deleting history cascades to its
events and clears references to deleted source visits. `tab_history` retains the
original opening time and latest closure state; pre-migration opening times are
unknown. Private profiles keep all of this in their existing in-memory database.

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
zig build test-ui                      # frontend behavior with mocked native replies
zig build test-services -Doptimize=debug
zig build test-internal -Doptimize=debug
zig build test-extensions               # extension package and production runtime checks
zig build test-agent -Doptimize=debug   # agent server, HTTP bridge and chat tab
zig build test -Doptimize=debug -Dtest-filter=FIDO --summary all
zig build test -Doptimize=fast -Dstrip=true --summary all
```

See [TESTING.md](TESTING.md) for what runs, the test fixture, limitations and
the explicit visible mode.

FIDO tests use the preserved independently generated protocol vectors, malformed
and tampered messages, a local WebSocket fixture, and hidden native WebKit views.
They do not scan Bluetooth or authenticate a real account. A real phone scan is
still required to verify hardware interoperability.
