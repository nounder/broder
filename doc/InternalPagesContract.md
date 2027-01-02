# Internal pages protocol v1

Settings, History, Bookmarks and Extensions use `origami://settings/`,
`origami://history/`, `origami://bookmarks/` and `origami://extensions/`.
Assets are fixed bundled files, never arbitrary filesystem paths. Each page has
`index.html`, `page.js`; shared files appear under `/shared/client.js` and
`/shared/style.css` on each host. Settings also serves the embedded icon
previews at `origami://settings/icons/<id>.webp` for the IDs listed below.
Production has no mock fallback.

JavaScript calls `window.webkit.messageHandlers.origami.postMessage({version:1,
id:"unique-string", document:globalThis.__origamiDocument, method, params:{}})`, receiving a Promise of
`{id,result}` or `{id,error:{code,message}}`. Maximum serialized request size:
64 KiB. IDs are strings of at most 128 characters. The host authorizes the
registered view, live main document and page-specific methods before dispatch.
The client unwraps result, throws structured errors, times out, and limits
outstanding requests. Native cancellation settles pending replies once.

`window.__origamiChanged({kind:"settings"|"history"|"bookmarks"|"extensions"})` invalidates a snapshot.
Native code passes data using structured JavaScript arguments. Clients also
refresh on visibility/pageshow to recover missed changes.

## Settings

The shared client exports `settings.get()` and `settings.patch({...})`.
`settings.get {}` returns editable JSON values separately from runtime status:

```json
{
  "values": {
    "zoom.default": 1,
    "zoom.sites": {"https://example.com": 1.25},
    "permissions.location": "ask",
    "permissions.microphone": "ask",
    "permissions.camera": "ask",
    "permissions.sites": {"https://example.com": {"microphone": "block"}},
    "links.sites": {"https://example.com": {"magnet": {"app": "Transmission", "default": true}}},
    "adblock.enabled": false,
    "display.highRefreshRate": false,
    "tabs.vertical": false,
    "tabs.trails": false,
    "tabs.addressBar": true,
    "tabs.navigationButtons": true,
    "tabs.reloadButton": true,
    "tabs.sidebarCut": false,
    "search.engine": "duckduckgo",
    "search.agent": null,
    "search.default": "engine",
    "appearance.appIcon": "classic",
    "appearance.glass": "regular",
    "appearance.frost": 1,
    "appearance.tint": null,
    "appearance.tintSecondary": null,
    "appearance.tintStrength": 0.4,
    "appearance.gradientAngle": 135,
    "appearance.grain": 0,
    "appearance.framePadding": 3,
    "appearance.frameCorners": "window",
    "appearance.frameRadius": 10,
    "appearance.frameBorder": "subtle",
    "appearance.frameShadow": 0,
    "downloads.directory": "/Users/example/Downloads"
  },
  "status": {
    "private": false,
    "defaultBrowser": {"isDefault": false, "pending": false, "error": ""},
    "passkeysAvailable": true,
    "adblock": {"installed": false, "updating": false, "status": "", "summary": ""},
    "engines": [{"id": "duckduckgo", "name": "DuckDuckGo"}, {"id": "brave", "name": "Brave Search"}, {"id": "kagi", "name": "Kagi"}, {"id": "ecosia", "name": "Ecosia"}, {"id": "google", "name": "Google"}, {"id": "duckai", "name": "Duck.ai"}],
    "agents": [{"id": "codex", "name": "Codex", "available": true}, {"id": "duckai", "name": "Duck.ai", "available": true}]
  }
}
```

`status.agents` lists every agent Origami can ask; `available` is true when
a launched agent's executable is installed on this Mac, and always for a chat
website such as Duck.ai.

`settings.patch` is the only settings-write method. Its params are the patch
object itself; omitted keys remain unchanged. For example:

```js
await settings.patch({
  "zoom.default": 1.25,
  "permissions.camera": "block",
  "zoom.sites": {"https://example.com": 1.5}
});
```

| Key | Accepted value and reset behavior |
| --- | --- |
| `zoom.default` | Finite number from 0.5 through 3; `null` resets to 1 |
| `zoom.sites` | Object merging canonical origins to zoom numbers; an origin's `null` removes its override |
| `permissions.location`, `permissions.microphone`, `permissions.camera` | `"ask"`, `"allow"`, `"block"`; `null` resets to `"ask"` |
| `permissions.sites` | Object merging origins to partial permission objects; a permission's `null` removes that override; an origin's `null` removes all its overrides |
| `links.sites` | Object of origins to maps of URL schemes; a scheme's `null` stops that site opening those links without asking, an origin's `null` removes all its schemes. Any other value is rejected: sites are allowed only from the app prompt |
| `adblock.enabled` | Boolean; `null` resets to false; enabling requires an installed filter |
| `display.highRefreshRate` | Boolean; `null` resets to false; true lets pages render at the display's full refresh rate (e.g. 120 fps) instead of ~60 fps, for web views created afterwards |
| `tabs.vertical`, `tabs.trails` | Booleans. Both default to false. Enabling Trails also turns on vertical tabs. |
| `tabs.addressBar`, `tabs.navigationButtons`, `tabs.reloadButton` | Booleans. All default to true. These choices apply to horizontal and vertical tabs alike. Hiding the address bar also hides Reload and preserves its setting. |
| `tabs.sidebarCut` | Boolean; `null` resets to false; true makes a window with vertical tabs end its sidebar below the last tab and leave the rest of that column out, so whatever is behind the window shows there. Application-wide |
| `search.engine` | An id from `status.engines`. `null` restores `"duckduckgo"`. |
| `search.agent` | An id from `status.agents`, or `null` to disable agent results. Installed agents are available in regular windows. Chat websites such as `duckai` are available in private windows too. |
| `search.default` | `"engine"` or `"agent"` selects which search option the palette offers first for ordinary queries. `null` restores `"engine"`. If the agent is disabled or unavailable in the current window, the engine handles searches without changing the saved preference. |
| `appearance.appIcon` | `"classic"`, `"koi"`, `"aurora"`, `"liquid"`, `"lotus"`, `"breaker"`, `"fuji"`, `"jade"`, `"moonrise"` or `"butterfly"`. `null` restores `"classic"`. The Dock icon changes immediately and loads again at launch. |
| `appearance.glass` | `"regular"`, `"clear"` or `"none"` (solid). `null` resets to `"regular"`. Frost applies only with glass enabled. Reduce Transparency forces a solid window. |
| `appearance.frost`, `appearance.tintStrength`, `appearance.grain`, `appearance.frameShadow` | Number from 0 through 1, stored to two decimals; `null` resets (frost 1, tint strength 0.4, grain 0, shadow 0) |
| `appearance.tint`, `appearance.tintSecondary` | `"#rrggbb"` color (stored lowercase) or `null` for no tint / a solid tint without gradient |
| `appearance.gradientAngle` | Whole degrees from 0 through 360; `null` resets to 135 |
| `appearance.framePadding` | Whole points from 0 through 20 around the page. `null` resets to 3. |
| `appearance.frameCorners` | `"window"` uses the native radius directly. `"concentric"` subtracts the padding from the native window radius, clamped at zero. `"custom"` uses `appearance.frameRadius`. `null` resets to `"window"`. |
| `appearance.frameRadius` | Saved custom radius in whole points from 0 through 28. `null` resets to 10. |
| `appearance.frameBorder` | `"none"`, `"subtle"` (hairline) or `"gradient"` (specular rim); `null` resets to `"subtle"` |
| `downloads.directory` | Existing absolute directory path; `null` resets to the default Downloads directory |

In snapshots, each `links.sites` scheme reports the app its links open in now:
`app` is its name, or `""` when it is no longer installed, and `default` is true
when the site follows the system's default app for the scheme rather than an
app the user picked.

The site maps cannot themselves be null. Origins must be canonical HTTP(S)
origins, without path, query, fragment, credentials or redundant default port.
Unknown keys, wrong types, embedded NUL, invalid origins, out-of-range/nonfinite
numbers and invalid directory paths reject the entire patch. A missing site
permission inherits its corresponding default; an explicit `"ask"` overrides it.

Zig decodes Foundation JSON into an owned typed `Patch`, with enums and tagged
unions for keys, permissions and reset operations. Application accepts this typed
value and validates it again before writing. All writes use one SQLite transaction;
any validation or storage failure leaves settings unchanged. Live-view changes and
invalidation events occur only after commit. An empty patch succeeds without
invalidating pages. Successful patches return `{}`. Forms retain focus and scroll.

Profile values use the native caller's session. Setting a profile-scoped tab
option to `null` clears the choice. Private sessions inherit the regular
profile's tab options until they make their own choices. `adblock.enabled`, `tabs.sidebarCut`,
`display.highRefreshRate`, `search.engine`, `search.agent`, `search.default` and every `appearance.*` key are application-wide;
appearance changes restyle all open windows immediately. In private browsing, a patch
mixing these global keys with profile keys is rejected
with `MixedScopes` before writes; send separate patches for the separate scopes.
This avoids claiming atomicity across independent SQLite databases. Regular-profile
patches can combine these keys because they share a database.

OS actions are separate from settings data. `commands.execute` accepts exactly
`{command:string}`, with the following enum values, only from Settings:

| Command | Behavior |
| --- | --- |
| `downloads.chooseDirectory` | Native picker; selection goes through the same validated patch service; returns `{cancelled:boolean}` |
| `browser.setDefault` | Starts OS confirmation; snapshot reports pending state |
| `system.openPrivacy` | Opens the fixed system Privacy destination |
| `profile.reveal` | Reveals the regular profile; rejected in private sessions |
| `adblock.update` | Starts filter update; progress/status through snapshot/events |

Other commands or extra params are rejected. Synchronous command replies are `{}`.
Default-browser and EasyList controls are labeled as application-wide.
This is a JSON API backed by the existing SQLite settings store; no separate
`settings.json` file or JSON editor is introduced.

## History

`history.query {query:string,cursor:null|string}` →
`{items:[{id:string,url:string,title:string,visitedAt:number}],cursor:null|string,private:boolean}`.
At most 100 items, newest first by `(visited_at,id)`. `visitedAt` is Unix seconds.
The opaque cursor is tied to the search string. IDs are decimal strings (i64).
`history.open {id:string}` resolves a visit in this session, opens its stored
HTTP/HTTPS/file destination in an ordinary tab, preserves exact provenance, and
returns `{}`. `history.delete {ids:string[]}` atomically deletes the exact visits
in the caller's session and returns `{}`. IDs use the same canonical i64 spelling;
empty lists, invalid IDs and extra keys are rejected. Missing visits are ignored.
Only after commit are related History pages notified. Checkboxes select visits;
Shift-click applies the clicked checkbox's new state to the inclusive range from
the previous checkbox click, in displayed order, including loaded pages. Search
changes clear selection; refresh retains selection only for surviving rows.
Delete is enabled with a nonempty selection and disabled while deletion is pending.

## Bookmarks

The `bookmarks` table holds rows of `type` `link` or `group`. A link may belong
to one group through `parent_id`; groups are top level and deleting one deletes
its links. A URL is bookmarked at most once. Links are created only natively:
**Bookmark This Page…** (⌘D) opens a dialog for the selected HTTP, HTTPS or file
page with its name (initially the page title) and an editable group box: pick a
group, type a new name to create one, or leave it empty. For a bookmarked page
the menu item and palette command read **Edit Bookmark** and the dialog also
offers Remove; Cancel changes nothing. **Show Bookmarks** is ⌥⌘B.
Typed palette queries list matching links after leading commands and the web
search suggestion, above tabs and history, titled `Group > Link` (a link without
a title shows its URL). A bookmarked page that is open offers its tab instead,
and a listed bookmark hides its history row.

| Method | Params | Result |
| --- | --- | --- |
| `bookmarks.get` | `{}` | `{items:[{id,type,title,url,parentId}],private}`; groups first, then links, each by title |
| `bookmarks.open` | `{id}` | Opens the link in a new tab; `{}` |
| `bookmarks.createGroup` | `{title}` | `{id}`; the trimmed title must not be empty |
| `bookmarks.update` | `{id,title?,parentId?}` | Renames a link or group, or moves a link into a group (`parentId` a group ID) or out of one (`null`); `{}` |
| `bookmarks.delete` | `{ids:string[]}` | Atomically deletes links and groups; missing IDs are ignored; `{}` |

IDs are canonical decimal i64 strings and titles at most 1024 UTF-8 bytes.
Each request is validated before its first write. Bookmarks belong to the
caller's session, so a private window's bookmarks are temporary. Committed
changes notify `kind:"bookmarks"`.

## Extensions

Installation starts from the **Add to Origami** native toolbar control on a Chrome
Web Store extension listing. Native code derives the source from the actual
selected tab URL; the store page never receives an installation message handler.
There is no paste form and no `extensions.prepare` method available to JavaScript.
Verified packages are staged without loading their executable content. The
Extensions page shows requested permissions and warnings before its Install
button consumes the native review token.

`extensions.get {}` returns:

```json
{"private":false,"busy":false,"installError":"","logPath":null,"pending":null,"items":[]}
```

Each installed item has `id`, `name`, `version`, `description`, `enabled`,
`active`, `restartRequired`, `icon`
(null or a data image), `permissions`, `granted`, `newPermissions`,
`declinedPermissions`, `origins`, `warnings`, `error`, and `logPath` (absolute
display path or null). `permissions` is everything the extension asked for at
its review and `granted` the part the user has allowed. `newPermissions` lists
what Origami can provide now and could not at the review: it is off until
`extensions.allowPermissions`, and the page shows it with Allow and Keep Off
buttons. `declinedPermissions` lists what the user kept off with
`extensions.declinePermissions`: it is off as well, asks for no attention, and
the page shows it with an Allow button. The top-level `logPath` identifies the
manager log; each item's `logPath` identifies its extension log. `enabled` is the
persisted requested state; `active` reports a currently loaded context. Re-enabling
an existing unloaded extension persists `enabled:true`, `active:false` and
`restartRequired:true` until browser restart. The UI keeps the checkbox checked,
labels the state **Enabled after restart**, explains the restart requirement and
disables Options. Setting `enabled:false` cancels pending activation. Initial
installation remains immediate after consent. This deferral avoids immediate
context reload, which repeats an install event and can clear extension data on
the current engine. Startup restoration is also gated: after four seconds from
controller creation, Origami refuses to load an existing context and keeps
`enabled:true`, `active:false`, `restartRequired:true` with a retry explanation in
`error`. The gate leaves a margin before WebKit's five-second restoration cutoff;
it preserves saved data by refusing unsafe restoration rather than risking a
repeated install event.
A prepared review in `pending` has the same package metadata plus a one-time
`token`. Native changes publish `kind:"extensions"`; the page refreshes its
snapshot without granting the store tab access to it.

| Method | Params | Purpose |
| --- | --- | --- |
| `extensions.get` | `{}` | Current installation state and pending review |
| `extensions.install` | `{token:string}` | Approve and install the prepared package |
| `extensions.cancel` | `{token:string}` | Discard a pending review |
| `extensions.setEnabled` | `{id:string,enabled:boolean}` | Persist requested activation; disable immediately or enable after restart |
| `extensions.remove` | `{id:string}` | Remove an installed extension |
| `extensions.options` | `{id:string}` | Open its options in an extension-owned view |
| `extensions.allowPermissions` | `{id:string}` | Allow everything in that extension's `newPermissions`, or in its `declinedPermissions` when nothing is new. The page cannot name permissions |
| `extensions.declinePermissions` | `{id:string}` | Keep everything in that extension's `newPermissions` off and move it to `declinedPermissions`. The page cannot name permissions |
| `extensions.openStore` | `{}` | Open the Chrome Web Store in an ordinary tab |
| `extensions.revealLog` | `{}` or `{id:string}` | Reveal the manager log or an installed extension's log in Finder |

Zig validates method names, exact keys, IDs and JSON types before dispatch. IDs
are exactly 32 lowercase letters `a`–`p`; tokens are bounded native identifiers.
Only the Extensions document can call these methods. In a private window,
`get` returns an empty private snapshot with `logPath:null`; mutations and log
reveal requests are rejected. Log paths are display-only text, never links or
bridge parameters. Native code derives the file from the optional validated ID;
arbitrary paths and extra keys are rejected. Missing paths disable the reveal
control and show an unavailable message; reveal failures use the page's alert.
Private
sessions and internal pages never receive an extension controller or appear in
extension tab adapters. File and other privileged tabs are also omitted from
extension tab enumeration. Extension pages have no internal-page bridge.

Reviewed `contextMenus`/`menus` permissions enable extension menu items on regular
website views. Optional permission requests remain denied. Sidebar APIs are
unavailable in the tested macOS 27.0.1 WebKit build; compatibility warnings say so.
The runtime's guarded sidebar SPI adapter does not establish current `sidePanel`
support.

Diagnostics persist in `<profile>/Extensions/Logs/runtime.jsonl` and
`<extension-id>.jsonl`, each capped by 2 MiB rotation with one `.1` predecessor.
Directory/file modes are `0700`/`0600`. Lifecycle events and WebKit context-error
notifications are recorded with common-secret and URL-payload scrubbing; this is
not a complete JavaScript console or network log. Extension contexts are marked
inspectable for Web Inspector.

## Native integration seam

`internal_pages.zig` exposes route classification and canonical URLs.
`internal_bridge.zig` wraps the Objective-C host with create/dispose/load/notify
and reply helpers. The host dispatch callback receives `(web, method, params,
replyToken)` as Objective-C IDs; the application resolves the current tab/window
from `web` at dispatch time. No retained Window pointer. Dispatch is main-thread.
Params/results are Foundation JSON values. Native replies take a JSON-compatible
result or an error code/message; tokens are once-only and cancelled on teardown.
The host returns a retained WKWebView and has its own navigation delegate.
AppKit frame/layout and the shell's input subclass remain integration concerns.

This document is the shared contract; coordinate changes before editing either
side. Security and actual WKWebView integration tests are required for cutover.
