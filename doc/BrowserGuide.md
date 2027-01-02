# Origami browser guide

Press **⌘K** to open the command palette or **⌘L** to edit the current address.

- [Tabs and windows](#tabs-and-windows) · [Appearance](#appearance) · [Zoom](#zoom)
- [Search and agents](#search-and-agents) · [Internal pages](#internal-pages) · [Extensions](#extensions)
- [Profile](#profile) · [Visit history and activity](#visit-history-and-activity) · [Private windows](#private-windows)
- [Website permissions](#website-permissions) · [Downloads](#downloads) · [Phone passkeys](#phone-passkeys)

## Tabs and windows

### Back, Forward and the address

**Back** and **Forward** sit beside the window controls, and the address field
follows them: before the tabs in the title bar, or above the tabs in the
sidebar when tabs are vertical. The field shows the site, not the whole
address. Click it or press **⌘L** to edit the full URL or search. Click
**Reload** at the right end of the field to refresh the page. While the page
loads, the same button shows **×**. Click it to stop loading.

The field marks two kinds of page:

- **Not Secure**, with an orange warning sign and an orange field, when the
  page came over HTTP from another computer. Anyone on the network between you
  and the site can read or change such a page and what you send to it. Pages
  this Mac serves to itself (`localhost`, `127.0.0.1`) and local files are not
  marked.
- **Not loaded**, with the site's name dimmed, when the address did not load
  and Origami's error page stands in its place.

An HTTPS page has no mark: WebKit does not load one whose certificate it cannot
verify. When the field is too narrow for the words and the whole site name, the
words drop out and the sign and the color stay. Before horizontal tabs the
field is 240 points wide, and narrows to 160 points as the window does.

Right-click beside these controls, or the empty space around the tabs, to show
or hide the navigation buttons, the address bar, or Reload. You can also use
**Settings → Tabs → Navigation controls**. When you show the address bar again,
Origami restores your Reload preference. Pop-up windows show their full address
in place of tabs and have none of these controls. The same two marks stand
before that address; a pop-up too small for the words keeps the sign. A long
address is cut at its end, but never inside the site's name: when the name
does not fit, it shows alone and is cut at its start, so the end of the name
is always in view. A user name written before the site's is left out.

A tab or pop-up window that a page opens stays empty, and says where it is
going, until a page arrives there. If that navigation ends without one, or the
page that opened it writes into it instead, it says `about:blank`. Until a
page has arrived, nothing in it can show a message, ask for a permission or
open a file picker.

### Vertical tabs

Choose **Switch to Vertical Tabs** in the command palette. When you open a link
in a new tab, it nests under the tab that opened it. Hover over the group and
click the control that replaces the parent tab's favicon to fold or unfold
the group. Folding a group that contains the selected tab selects the parent.

The address field moves from the title bar to the top of the sidebar, below
**Back** and **Forward**.

Drag the sidebar edge to set its width between 140 and 600 points.
Double-click to restore the default of 242 points. Origami saves the width
for all windows. To return to the tab strip, choose **Switch to Horizontal Tabs**.

**Cut unused sidebar space** in Settings, off by default, ends the sidebar
below the last tab. The window leaves the rest of that column out, so whatever
is behind it shows there and takes the clicks. The cut follows the tabs as they
open and close, and goes away in full screen or when the tabs reach the bottom.

### Tab menu and colors

Right-click a tab for what concerns that tab: **Close Tab**, **Close Other
Tabs**, **Move to New Window**, **Copy Address** and **Tab Color**. Extensions
that offer actions for the tab add an **Extensions** submenu below them.
Right-click the empty space around the tabs, or beside the navigation controls,
for the bar itself: **Extensions**, **Vertical Tabs**, **Trails** and the three
navigation controls.

Click a swatch under **Tab Color** to give the tab a color, or the crossed-out
circle to take it away. In vertical tabs with trails, one tint lies behind the
tab and every tab nested under it. A nested tab with its own color tints the
tabs under it instead. In the horizontal strip, or with trails off, only the
tab that has the color shows it. A tab keeps its color across restarts, in
another window, and when it is closed and reopened.

### Opening and restoring tabs

**New Tab** (`⌘T` or the plus button) immediately creates and selects a tab.
Its native command palette sits directly on the window glass, in the same
position as the palette over a web page. Empty tabs have no WebView. Opening an
address creates one in that same tab. Search drafts follow native tabs when
switching or moving between windows. Escape clears the draft while keeping the
embedded palette visible. On web pages, Escape still dismisses the overlay.
**Reopen Last Closed** (`⇧⌘T`) restores the most recently closed tab or window.
The File menu and command palette also offer separate commands for each.
Ambiguous input such as `immiseration.`, `3.14`, or an email address uses the
default search. Domains, IP addresses, `localhost`, and explicit URLs open directly. Prefix
input with `? ` to force a search (for example, `? example.com`), or use
`http://` / `https://` to explicitly navigate to an unusual hostname.

An address typed without `http://` or `https://` opens over HTTPS. Only this
Mac's own names and one-word local names such as `intranet/` open over HTTP.
If the site does not answer over HTTPS, the error page says so and offers the
same address over HTTP, with a warning that such a page can be read and changed
on the way. Nothing loads over HTTP until you click that link. The offer is
left out when HTTP would fare no better (the site cannot be found, or the Mac
is offline), when the site answered and sent the tab elsewhere first, and for
an address you typed with `https://` yourself.

Middle-click or `⌘`-click a link to open it in a new tab behind the current
one. Hold `⇧` as well to switch to the new tab, or `⌥` to open a new window.

HTTP and JavaScript redirects follow local OAuth callbacks across hosts and
ports. Top-level links and redirects to app URL schemes open the registered
macOS app with the original callback URL. Subframe navigations and download
requests cannot launch apps. Internal and extension URLs keep their separate
navigation rules.

Press `⌘R` to reload the current page. For **Reload from Origin**, use
`⌃⇧R` (Ctrl+Shift+R) or `⌥⌘R`.
If an HTTP(S) destination fails to load, an error page keeps that destination
in Open Location. Reload retries the failed address, including after a redirect.

The address names the page on screen. When you send a tab somewhere, with an
address, a bookmark, Back or Forward, it shows the destination at once. When a
page sends itself somewhere, by a link or a script, the address changes once
the new page arrives, so a page cannot sit under the address of a site that has
not answered. History records a page when it arrives.

### Appearance

Choose a design in **Settings → App Icon** to change the Dock icon immediately.
Origami remembers your choice across launches and shares it with private windows.
Choose **Classic** to restore the default paper crane. Finder and the Dock when
Origami is closed use Classic. Window presets and **Reset Appearance** leave
your icon choice alone.

Horizontal tabs share the width the navigation controls leave, up to 234 points each. If a title
no longer fits, hover to see it in a tooltip. The accessibility label always
includes the full title.

A spinner surrounds the favicon while a page loads. New tabs expand from the
icon and reveal their titles as they open. These animations respect Reduce
Motion. A speaker marks tabs playing audio, including background tabs.
Closing a tab stops its media and scripts.

Both palettes use frosted Liquid Glass on the supported macOS versions. A slim scrollbar has a dedicated gutter beside the results.
Windows use Regular glass and 3 pt of page padding by default. A single glass
surface spans the tab bar or sidebar and all four edges of the page. At full
frost, Regular glass uses an opaque window backing. Clear glass and lower
Frost settings let the desktop show around the page frame.
**Settings → Appearance → Glass → Off**
removes the window glass and desktop blur. Tabs and palettes keep their own
glass effects. Reduce Transparency keeps the window background solid.

Under **Settings → Appearance → Page frame → Corners**, the default
**Match window radius** gives the page and window the same corner radius.
**Follow window curve** subtracts the padding from the window radius to keep
the gap even. **Custom radius** uses the saved slider value. The page clip,
border and shadow follow the selected shape in both tab layouts.

### Moving tabs

Links opened in new tabs follow their source tab and earlier links opened from
it, in opening order. The strip adjusts every tab's width after insertion.
**Next Tab** is `⌘⇧]` or `⌃Tab`. **Previous Tab** is `⌘⇧[` or
`⌃⇧Tab`. Both wrap around the tab list.

Drag a tab within or between windows without reloading its page. The tab
strip slides neighboring tabs into their new positions as the pointer enters
their bounds, then settles the dragged tab into its slot on release. Hovering
shows a contents preview without a title. A web page's drag image uses that same
preview outside a tab strip and switches back to a tab image inside either
window's strip. Built-in pages keep their tab image throughout the drag. Each image
keeps its size during the drag. Drop targets follow the current fitted tab
widths. Release outside all tab strips to open a new window.
Press Escape to cancel. A one-tab source window disappears as the drag leaves
it and stays hidden for the rest of the drag. It closes after a successful move
and returns on cancellation. Tab order is saved automatically. Private tabs move
only between windows sharing their private browsing session.

### Files and uploads

Drop files from Finder onto the tab strip to open them at a specific position.
Files appear as tab-shaped previews during the drag. Multiple files open as
adjacent tabs in their drag order, with the first selected. Pages load directly
from `file://` URLs, with access to their containing folder for relative assets.
Directories and missing or unreadable files are skipped. Formats WebKit cannot
display show an explanation instead of downloading a duplicate. Drop files onto
a website's upload target or file input to send them to that page. WebKit supplies
native drag events and file access. Unhandled page drops do not navigate away.
Website file inputs open a native macOS picker attached to their browser window,
including multiple-file and folder uploads, with native file-type filters from
the input's `accept` hints. Changing tabs or closing/navigating
the page cancels an unfinished picker.

### Pop-up windows

Pages requesting a popup through `window.open()` open in a separate compact
native window with a read-only address and no tab strip. Tabs and popups share
the same favicon, loading indicator and audio icon. The popup displays these
alongside the address in its plain header, after **Not Secure** or **Not
loaded** when the address field of another window would say so. Only tabs use capsule, selection
and hover styling. Popups have no command palette or URL editing. Header clicks,
Open Location (`⌘L`) and Command Palette (`⌘K`) cannot open an editor.
WebKit distinguishes
explicit `popup` and legacy feature requests from ordinary new tabs, including
`noopener`, `noreferrer` and `popup=no`. Requested viewport size and screen
position are honored within the display's available area. Popups remain
resizable and keep native window controls. All requested or restored popup
frames are validated before reaching AppKit: invalid numbers use safe defaults,
dimensions are bounded by a 240×160-point minimum viewport and the display's
usable area, and the entire window stays clear of the menu bar and Dock. A
display smaller than the UI minimum takes precedence. Off-screen saved frames
are fitted to a connected display when restored. Website feature flags cannot
hide the address/close controls or enter native fullscreen. New script-created
windows require WebKit's user-gesture authorization. Page-load scripts cannot
open unsolicited windows. A blocked request briefly shows “Pop-up Window Blocked”
in its source tab, then leaves an Open Blocked Pop-up icon. Clicking it opens the
most recent blocked request once, including download requests. The icon keeps
only what the page could have opened itself: a web address, or a local file
when the page is a local file. A `data:` address is not kept. Navigating away
or closing the source tab discards that request. Switching or moving the tab
preserves it. Named windows, `window.opener`,
`postMessage` and script-driven closing retain their WebKit browsing context.
Private popups share the opener's private session. Popup presentation and size
survive restart and Reopen Last Closed Window. Popups remain single-page and
tabless: New Tab (`⌘T`) and other tab-adding actions are disabled, without
forwarding them to another window. Tab and file drops and extension requests
cannot add a second page. Pages opened by `window.open()` can close their own tab or
popup with `window.close()`, including after moving to another window.

### Menus and shortcuts

Use **File → Open File…** (`⌘O`) to open one or more local files in tabs.
**Save Page As…** (`⌘S`) captures the current page as a self-contained
`.webarchive`. **Print…** (`⌘P`) opens the macOS print panel, including Save as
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
the Origami menu. Open File, Save Page, Print, Full Screen and Minimize are also
available through the command palette.

Page context menus start with Back and Forward, disabled when unavailable.
Link menus contain Open Link in New Tab and Open Link in New Window. Both are
disabled for a link to a local file, unless the page is itself a local file.
Targeting an image, video, or audio adds Copy Image URL, Copy Video URL, or Copy
Audio URL, including media inside links. Use
**Develop → Show Web Inspector** (`⌥⌘I`) or a non-link menu's **Inspect Element**
to inspect a page in WebKit's separate inspector window. The inspector's Open in
New Window action opens resources in Origami, using the inspected page's browsing
session.

### Zoom

Trackpad pinches and **⌘**-scroll use one native WebKit magnification path.
Origami converts Command-wheel into native gestures, so websites such as Figma
can handle Safari's gesture events whether Mac Mouse Fix is enabled or disabled.
If the website does not cancel the gesture, WebKit magnifies around the pointer
(100% to 300%). Ordinary scrolling still scrolls.

**⌘+ / ⌘− / ⌘0** also reach the website first. Unhandled **⌘+ / ⌘−** changes
the saved website zoom. Unhandled **⌘0** resets both website zoom and the current
page's magnification. Local HTML files and other documents without a website
origin zoom within their own tab, without changing saved website or default
zoom. Zoom routing uses AppKit/WebKit APIs without injecting JavaScript into
websites.

## Search and agents

In **Settings → Search**, choose **DuckDuckGo** (the default), **Brave Search**, **Kagi**,
**Ecosia**, **Google**, or **Duck.ai** as the search engine. Under **Search agent**,
choose **Codex** if installed, **Duck.ai**, or **None** for the engine alone.

**Default search** starts on **Search engine**. Choose **Search agent** to put
the agent first for ordinary queries. Press Return to use the first result,
↓ then Return to use the other, or ⌘↵ to open the selected result in a
background tab. The choice applies to all windows. If the agent is unavailable
or disabled, Origami uses the engine and keeps your preference.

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
own threads, so a chat tab restored after Origami restarts shows its conversation
and continues it, and the conversation is also listed in Codex itself. Chats
are not added to browsing history. Closing a chat tab, or leaving the chat for
another page, even another chat, stops an answer that is still running and
releases the conversation in Codex three seconds later, unless a tab shows it
again first.
The conversation stays saved, though Codex does not keep the unfinished answer
of a turn that was stopped.

An image in an answer is not loaded until you click **Show image**. Loading it
tells the image's site the address, and a page the agent read could have had
that address written with words from your conversation in it. The button names
the site, and its tooltip shows the whole address. An image that cannot load
becomes a link to it.

The agent logic is JavaScript running in its own WebKit realm with no network
or file access. Zig's `std.http` exposes it to chat tabs on a loopback port and
relays requests through WebKit message handlers. The realm talks to
`codex app-server` through the same bridge. Codex runs read-only, with
approvals off, in an empty directory inside the profile. The server runs only
while Codex is the chosen agent: choose another agent, or none, and its port
closes. A chat left open then says that it lost the agent, and reloading it
continues the conversation once Codex is chosen again. The server answers chat
tabs only. It refuses what a browser marks as asked for by a page of another
site, or of another port on this Mac, and Origami does not follow a site's
redirect to a chat address. Codex itself is one `codex app-server` process shared
by every chat. It starts when **Ask Agent** is highlighted in the palette
(including by default) or you open a chat tab, and stops after half an
hour without use. See [the agent bridge](../src/agent.zig) for an overview of how
the browser communicates with the agent. Set `ORIGAMI_CODEX_PATH` to use a specific `codex` executable.

This is a proof of concept. Answers come from ChatGPT's Instant model (GPT-6
Sol at low reasoning effort) until you pick another model or effort from the
picker beside the chat's input. Your selection applies to the current chat and new chats.
Other open chats keep their settings. Origami leaves out your
plugins, MCP servers and the other tools an answer does not need. It turns off
each MCP server by name, so if Codex cannot report which servers it has, no
conversation starts and the chat says why. File and image attachments are not
supported.

## Internal pages

Open Settings, History, Bookmarks, and Extensions from the menus, the command
palette, or their addresses (`origami://settings/`, `origami://history/`,
`origami://bookmarks/`, and `origami://extensions/`). Press **⌘D** to bookmark
a page and **⌥⌘B** to show bookmarks. Downloads uses a native page.

Settings includes default-browser selection, phone-passkey status, zoom,
EasyList, website permissions, the download folder and profile-folder access.
Default-browser, search and EasyList controls apply across windows, including private
windows. Site permissions and zoom follow the current browsing session. The search field
at the top shows only the settings that match, by name, description, menu
choice or website, and marks the words it found. History uses
Unicode search and Load More pagination. Selecting a result preserves its exact
visit identity. Internal pages do not create browsing-history records.

Each internal page has an isolated, nonpersistent WebKit configuration and a
small native request/reply bridge. Websites cannot use that bridge or open a
privileged internal page. Bundled scripts render stored titles and addresses as
text. No frontend framework or remote assets are required.

See the [internal pages contract](InternalPagesContract.md) for the native
bridge, settings keys, reset behavior, and private-session scope.

## Extensions

Browse the Chrome Web Store in a regular tab, open an extension listing, then
choose **Add to Origami** in the browser toolbar. Origami downloads and verifies the
signed package, stages it without executing extension code, and opens
**`origami://extensions/`** for a permissions review. Choose **Install** to activate
it, or **Cancel** to discard it. The store page never receives Origami's privileged
internal bridge.

Installed extension action icons appear on the right side of the native toolbar.
Use the Extensions page to enable, disable or remove extensions and open their
options. Reviewed `contextMenus`/`menus` permissions allow extension entries in
website context menus. Website access is limited to regular HTTP(S) pages.
Private windows, internal pages and local files are excluded. Extensions run through WebKit's
public `WKWebExtension` APIs, so Chrome compatibility is partial. Automatic
updates, native messaging and optional permission grants are not supported.

An extension gets the permissions Origami could provide when you reviewed it.
If a newer Origami can provide another one that it asked for, its card on the
Extensions page shows it under **New permissions**, and it stays off until you
choose **Allow**. Choose **Keep Off** to answer no: the card then lists it under
**Permissions kept off**, where you can still allow it later. While a question
waits for an enabled extension, the Extensions menu button in the toolbar shows
an orange dot and its menu starts with **Review New Permissions…**.

An extension's options and its other pages of its own open in a plain window
without an address. Its title starts with **Extension:** and then names the
extension, since everything else in that window is written by the extension.

An extension you install now is served from a `chrome-extension://` address,
as in Chrome, because store extensions build such addresses themselves. One
installed earlier keeps its `webkit-extension://` address and its saved data.
Remove it and add it again to move it.

Re-enabling an installed extension takes effect after restarting Origami. The
checkbox stays on with an **Enabled after restart** label. Turn it off to cancel.
Options stay unavailable while activation is pending. Deferring activation avoids
the immediate WebKit reload path that repeats an install event and can cause
extensions such as Are.na to clear saved authentication. If startup is too slow
for safe restoration, Origami leaves the extension inactive, preserves its data
and asks you to restart again. Initial installation still activates after consent.

The Extensions page also shows persistent diagnostic log paths and **Show in
Finder** actions. You can also find the logs in the active profile under
`Extensions/Logs/`. `runtime.jsonl` contains manager activity and `<extension-id>.jsonl` contains an
extension's events. These capture lifecycle events and WebKit-reported errors,
not every console message or network request. Extension contexts are inspectable
with Web Inspector for deeper debugging.

The [extension compatibility report](ExtensionsCompatibility.md) covers
supported APIs, limitations, and results for individual extensions.

## Profile

Origami stores its database at `~/Library/Application Support/Origami/Origami.sqlite`
and uses WebKit's default persistent website data store. Set
`ORIGAMI_PROFILE_DIRECTORY` to change the profile directory.
[Database migrations](../src/database.zig) preserve existing history IDs and
data. Version 10 stores tab relationships and whether each trail is folded.
Version 11 stores tab colors.

Origami filters history with a Zig Unicode matcher in SQLite. It stores no
separate full-text index or normalized copy of the history. Tabs reuse a
bounded favicon cache, with separate caches for private sessions. Site icons
are read as PNG, ICO, JPEG, GIF or WebP. A site that offers only an SVG icon
shows its `/favicon.ico` if it has one, and otherwise no icon of its own.

## Visit history and activity

Each committed HTTP, HTTPS, or file navigation creates a `visits` row with its
`tab_id` and optional `source_visit_id`. Opening a history result preserves that exact visit
ID as the origin, including palette results and new windows. Link origins are
captured before loading, so later changes to the opener cannot change the trail.
Reloads, back/forward, and same-document push/pop/hash navigations create visits.
`replaceState` updates the current visit. Provisional failures retain the displayed
visit. `visited_at` records commit time even for never-focused background pages.

`visit_events` stores only `focus` and `blur`, linked to the visit. Blur reasons
include tab/window switching, leaving the app, navigation, close, quit, sleep,
session inactivity, and idle timeout. Only the selected page in the foreground,
visible browser window receives focus. Native keyboard, button, scroll, drag,
and gesture input refreshes the five-minute idle deadline. Passive mouse motion,
page scripts, loading, and media playback do not. The grace period counts as
active time. A late timer records idle blur at the deadline. Fresh input starts
focus again. Sleep/wake alone does not resume activity.

Events include a per-launch `session_id`, Unix `timestamp`, and `monotonic_at`
(seconds of system uptime). Derive durations by pairing focus with the next blur
for that visit/session and subtracting monotonic timestamps. Unmatched focus
is ignored. There are no stored active intervals, checkpoints, or crash recovery.
Closing a live tab retains visits and events. Deleting history cascades to its
events and clears references to deleted source visits. `tab_history` retains the
original opening time and latest closure state. Pre-migration opening times are
unknown. Private profiles keep all of this in their existing in-memory database.

## Website permissions

Settings provides Ask, Allow, and Block defaults and per-site overrides for
location, camera, and microphone. Requests use Origami's permission dialog.
Allow and Block save the site's decision, while Not Now dismisses only that
request. A site appears in Settings once a decision is saved for it, not when
it asks. Navigating, switching tabs, or closing the page cancels an unfinished
prompt. Private windows keep these decisions in their temporary profile.

A page chooses the moment its prompt appears, so the prompt guards against a
click meant for something else. Allow stands alone at the left of the dialog,
away from where the buttons of a page's own messages stand; Block and Not Now
take those places. Allow does nothing for the first half second, and Return
never answers a permission prompt. Escape answers Not Now.

Messages a page shows with `alert()`, `confirm()` and `prompt()` name the site
of the frame that asked, and say **Embedded page at** before it when another
site's frame inside the page asked. A tab in the background cannot show a
message, a permission prompt or a file picker over the tab you are looking at:
the page gets the answer it would get if you had dismissed it.

Websites can check these permissions with `navigator.permissions.query()`.
WebKit may report `prompt` before a feature has been requested, to limit
fingerprinting. macOS access is still required independently of a site's saved
Allow decision and can be managed in Privacy & Security.

Origami registers a Core Location provider for each WebKit process pool on
macOS. After website approval, it requests system authorization when needed
and forwards location updates and failures to WebKit. High accuracy requests
use Core Location's best accuracy. Updates stop when the last page stops
requesting them. Disabled services and system denial produce an error instead
of leaving the page waiting for coordinates.

## Downloads

Starting a download opens the Downloads page in that window, or focuses its
existing Downloads tab. It shows live progress and received/total sizes, with
Cancel and Retry actions. Completed files can be opened or shown in Finder.
Clear Finished removes their records while keeping files on disk. You can also
open Downloads from the command palette or with `⌥⌘L`.

Server attachments and JavaScript downloads, including generated blob and data
URLs, save to Downloads by default. Choose another folder in Settings. Files with
the same name get a numbered suffix instead of replacing an existing file.
The download button in the PDF viewer's bottom overlay saves the displayed
document through the Downloads manager. Like every other download, that file is
marked as coming from the web, so macOS checks it before opening it.

## Phone passkeys

Origami supports QR-based FIDO hybrid authentication and registration using a
nearby phone. Scan the QR code with the phone's camera, enable Bluetooth on
both devices, and approve the request on the phone. Each request uses a fresh
QR code. Origami does not save credentials or phone pairing secrets.

The Zig protocol implementation handles CBOR, caBLE v2 advertisements, the
Noise handshake, encrypted CTAP messages, account selection, PRF and largeBlob
extensions. CoreBluetooth discovers the phone. Foundation's
`URLSessionWebSocketTask` handles the tunnel's asynchronous DNS, TLS and network
I/O. This does not depend on Zig's `std.Io` networking backend. Native callbacks
are delivered on the main queue, without blocking it while waiting for I/O.

WebKit validates website origins and RP IDs and constructs native JavaScript
credentials. Origami checks AuthenticationServices support at runtime. Request interception, routing, cancellation
and session teardown live in Zig. Settings reports when the current macOS version
is unsupported. Local Mac credential-store provisioning and physical security
keys are not part of this phone flow. Conditional autofill probes do not open
dialogs or start Bluetooth. Cancellation, navigation, tab changes, and window
closure release the session. Explicit requests expire after two minutes.

## Private windows

**File → New Private Window** (`⇧⌘N`) opens a purple window with fresh,
nonpersistent WebKit storage and an in-memory SQLite database. Regular windows
continue using the existing shared profile. Private tabs, history, permissions,
site zoom, download records, and favicon caches stay out of that profile.

History, search, and reopening closed tabs or windows work within private
storage while a related private window remains open.
Links, pop-ups, and windows created from a private window inherit its mode and
storage. Moving a tab preserves its live page and login. Independently opening
another **New Private Window** creates separate storage. Related private windows
can find each other's tabs, just as regular windows do. Other window groups
cannot see them.

Closing the last related private window releases its database, website storage,
cache, and download manager, and cancels outstanding downloads and icon requests.
Closing a parent first does not disrupt its children. Private windows are never
restored after restarting. Files already downloaded remain on disk. EasyList
installation and its enable/disable setting remain application-wide preferences.
