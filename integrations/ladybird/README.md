# Ladybird engine for Broder

WebKit remains the default. `BRODER_ENGINE=ladybird` opts into an experimental
native Ladybird backend inside Broder's existing AppKit tabs. It does not open
Ladybird's browser UI or use WebKit to render Ladybird pages.

The adapter is pinned to `b03e6d2bc9676d7f4f70054cadf78eb56ee969f5`, the last
revision before [upstream removed its AppKit frontend](https://github.com/LadybirdBrowser/ladybird/commit/6fede798d6d52eb36a9f2010503a964cf91ec569).
Updating this pin requires porting and testing the bridge against that revision;
Ladybird does not provide the stable embedding ABI used by Broder. The small
versioned C ABI in `broder_ladybird.h` is **our** boundary to its C++ libraries.

## Build

Use macOS, Xcode's command line tools, Python 3, CMake 3.30+, Ninja, autoconf,
autoconf-archive, automake, libtool, pkg-config and nasm. Ladybird's vcpkg setup downloads and
builds its remaining dependencies; the first build is substantial. See the
[pinned upstream build instructions](https://github.com/LadybirdBrowser/ladybird/blob/b03e6d2bc9676d7f4f70054cadf78eb56ee969f5/Documentation/BuildInstructionsLadybird.md).

From Broder's root:

```sh
zig build ladybird -Dladybird-jobs=6
zig build exe
```

The `ladybird` step runs `python3 integrations/ladybird/build.py --smoke`.
It verifies page creation, JavaScript title changes, navigation history,
zoom, find and teardown in an unshown native window with a temporary profile.
It also runs Broder's native Ladybird integration test through the Zig loader,
including moving a live Ladybird page between Broder windows.

The script checks out the exact revision in `.build/ladybird`, builds the
upstream AppKit runtime and `libbroder_ladybird.dylib`, and prints their paths.
`--source /absolute/path/to/ladybird` can reuse an existing checkout at that
revision. It refuses to switch an existing checkout to a different revision.
The CMake hook adds the bridge target without editing upstream source files.

## Run

```sh
BRODER_ENGINE=ladybird \
BRODER_LADYBIRD_LIBRARY="$PWD/.build/ladybird/Build/release/broder/libbroder_ladybird.dylib" \
BRODER_LADYBIRD_EXECUTABLE="$PWD/.build/ladybird/Build/release/bin/Ladybird.app/Contents/MacOS/Ladybird" \
BRODER_PROFILE_DIRECTORY="$PWD/.build/ladybird-profile" \
./zig-out/bin/broder
```

The profile override is optional. Ladybird's cookies and engine data live in
`Ladybird/` beneath Broder's selected profile; WebKit's website data is separate.
Tabs and history continue to use Broder's SQLite store. Omit `BRODER_ENGINE` or
set it to `webkit` to use WebKit. An unknown engine, missing bridge, incompatible
ABI or failed initialization reports an error; Broder never silently falls back.

The runtime bundle and its libraries must stay at their build paths. This is a
development integration; `zig build bundle` does not redistribute Ladybird.
The bridge locates the upstream helpers and resources using the supplied runtime
executable, and runs LibCore on Broder's AppKit loop. The loaded library and its
application object have process lifetime. Pages revoke callbacks and release
their native views when closed.

## Current boundary

The backend supports native rendering/input, navigation, back/forward, ordinary
reload, stop, title/URL/loading events, site zoom, find, and normal links opened
in new Broder tabs/windows. Native start, history and settings pages remain
Broder UI.

The following are not integrated for Ladybird: independently isolated private
windows, Broder's permission/passkey/download/ad-blocking adapters, script-created
popups with opener adoption, fullscreen, Web Inspector, host-side JavaScript
result evaluation, WebKit content previews, and cache-bypassing reload. Unsupported
interface operations return `error.Unsupported`; private window and inspector
menu actions are unavailable. Website JavaScript itself runs in Ladybird.
Upstream native page dialogs and file pickers retain their upstream behavior.
The pin predates subsequent Ladybird fixes and is intended for development.

## Interface

See [the engine contract](../../src/Engine.zig) and
[implementation guide](../../src/engine/README.md). No Ladybird headers or C++
libraries are needed for a normal Broder build. Zig translates the bridge's
small C header so field layout and callbacks share one ABI definition.
