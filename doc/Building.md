# Building Origami

Origami uses Zig for the browser, AppKit for windows, WebKit for web content,
and SQLite for profile data. [RUI](../lib/rui/README.md) renders the command
palette, downloads page, and dialogs with SwiftUI. The root build imports RUI
as a local Zig package and builds it automatically.

## Requirements

- macOS 27 or newer
- Xcode with the macOS 27 SDK and Swift 6
- Zig 0.17.x

## Build and install

Run these commands from the repository root.

| Command | Result |
| --- | --- |
| `zig build install` or `zig build` | Build, sign, and install `~/Applications/Origami.app` without launching it |
| `zig build bundle` | Build and sign the app in the Zig cache without installing it |
| `zig build exe` | Write the executable to `zig-out/bin/origami` |
| `zig build check` | Check the app and tests without generating binaries |

The default `safe` mode keeps runtime checks and debug information. Use
`-Dstrip=true` to omit debug information or `-Doptimize=debug` for faster
development builds. To check changes continuously without opening a window,
run the second command below.

```sh
zig build install -Doptimize=debug
zig build check -Doptimize=debug --watch -fincremental
```

See [Testing](Testing.md) for the browser and RUI test commands.

## Signing and installation

Origami uses bundle ID `org.libred.origami` and registers for HTTP and HTTPS.
Signing uses the `kbdcmd-dev` identity when available and falls back to ad hoc
signing. To install an ad hoc build at a different location, run

```sh
zig build install -Dbundle-dir=/tmp/Origami.app -Dsign-identity=-
```

The command-line options override `ORIGAMI_BUNDLE_DIRECTORY` and
`SIGN_IDENTITY`. Installation replaces the bundle atomically. An open copy
continues running the old executable until you restart it.

## Packaging

[The root build](../build.zig) assembles the executable, `Info.plist`,
[app icon](../res/AppIcon.icns), Unicode license, internal pages, and agent
assets into an unsigned bundle. [The packager](../lib/package.zig) signs it
with the app entitlements. Other Zig build steps can consume the signed bundle
through the named lazy path `Origami.app`.

Zig caches assembly and signing. Installation copies and verifies the cached
bundle before publishing it because the destination can change outside the
cache. Internal pages and agent assets are embedded in the executable and
copied into `Contents/Resources/` before signing. Both the standalone binary
and the app can load these assets independently of the working directory.

Classic is the signed bundle icon. The app loads the selected
[alternate Dock icon](../res/icons) from `Contents/Resources/AppIcons/`.
The standalone executable embeds the alternates so it can run on its own.
Both builds embed the small [Settings previews](../res/internal/settings/icons).
