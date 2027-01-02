const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = optimizeOption(b);
    const strip = b.option(bool, "strip", "Omit debug information (faster optimized builds; reduced crash diagnostics)") orelse false;
    const sdk = std.mem.trim(u8, b.run(&.{ "xcrun", "--sdk", "macosx", "--show-sdk-path" }), "\r\n ");

    const rui_module = b.dependency("rui", .{
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .sdk = sdk,
    }).module("rui");

    const app = b.addExecutable(.{ .name = "origami", .root_module = nativeModule(b, target, optimize, sdk, rui_module, .bundle) });
    app.root_module.strip = strip;
    const bundle = addBundle(b, app);
    b.getInstallStep().dependOn(&bundle.install.step);
    b.step("bundle", "Build the cached signed Origami.app artifact without installing").dependOn(&bundle.sign.step);

    // Only the standalone executable needs its own copy of the full-size artwork.
    const standalone = b.addExecutable(.{ .name = "origami", .root_module = nativeModule(b, target, optimize, sdk, rui_module, .standalone) });
    standalone.root_module.strip = strip;
    const executable = b.addInstallArtifact(standalone, .{});
    b.step("exe", "Build just the executable in zig-out/bin").dependOn(&executable.step);

    // Everything the tests need besides Origami itself is one program, test/fixture.zig.
    const fixture = b.addExecutable(.{
        .name = "origami-test-fixture",
        .root_module = b.createModule(.{ .root_source_file = b.path("test/fixture.zig"), .target = target, .optimize = optimize, .link_libc = true }),
    });
    const fixture_options = b.addOptions();
    fixture_options.addOptionPath("path", fixture.getEmittedBin());

    const test_runner: std.Build.Step.Compile.TestRunner = .{ .path = b.path("test/runner.zig"), .mode = .server };
    const filter = b.option([]const u8, "test-filter", "Run native and fixture tests matching this name");
    const update_tab_snapshots = b.option(bool, "update-tab-snapshots", "Update the checked-in native tab screenshot baselines") orelse false;
    const visible_tests = b.option(bool, "visible-tests", "Show test windows on the desktop (default: hidden)") orelse false;
    const snapshot = b.option([]const u8, "snapshot", "Save a native test-window PNG");
    const tab_snapshots = b.option([]const u8, "tab-snapshots", "Directory for native fitting, insertion, and loading tab PNGs in light and dark appearances");

    const tests = b.addTest(.{
        .root_module = nativeModule(b, target, optimize, sdk, rui_module, .tests),
        .test_runner = test_runner,
    });
    tests.root_module.addOptions("test_fixture", fixture_options);
    tests.root_module.addAnonymousImport("fido_vectors", .{ .root_source_file = b.path("test/fido_vectors.zig") });
    tests.root_module.strip = strip;
    // A failing test says where it failed, in an optimized build too.
    tests.root_module.error_tracing = true;
    for ([_][]const u8{ "test/native.m", "test/permissions.m", "test/fido_native.m", "test/tab_snapshots.m", "test/internal/host.m" }) |source|
        tests.root_module.addCSourceFile(.{ .file = b.path(source), .flags = &.{ "-fobjc-arc", "-fblocks" } });

    const test_step = b.step("test", "Run every test: native, fixture, JavaScript and extension runtime");
    const native_shards: usize = if (filter != null or update_tab_snapshots or visible_tests or snapshot != null or tab_snapshots != null) 1 else 8;
    for (0..native_shards) |shard_index| {
        const run_tests = addNativeTestRun(b, tests, .{
            .filters = if (filter) |f| &.{f} else &.{},
            .shard_index = shard_index,
            .shard_count = native_shards,
            .update_tab_snapshots = update_tab_snapshots,
            .visible_tests = visible_tests,
            .snapshot = snapshot,
            .tab_snapshots = tab_snapshots,
        });
        test_step.dependOn(&run_tests.step);
    }

    // The installer, extension package and UI API tests in test/fixture.zig.
    const package_helper = addObjcProgram(b, target, sdk, "origami-package-helper", &.{ "src/extension_package.m", "src/extension_patterns.m", "test/extensions/package_main.m" }, &.{ "Foundation", "Security", "WebKit" }, &.{ "-fobjc-arc", "-fblocks", "-Wno-deprecated-declarations", "-DORIGAMI_EXTENSION_PACKAGE_TESTING=1" });
    const fixture_paths = b.addOptions();
    fixture_paths.addOptionPath("fixture", fixture.getEmittedBin());
    fixture_paths.addOptionPath("packager", bundle.packager.getEmittedBin());
    fixture_paths.addOptionPath("package_helper", package_helper.getEmittedBin());
    fixture_paths.addOption([]const u8, "zig", b.graph.zig_exe);
    const fixture_tests = b.addTest(.{
        .name = "origami-fixture-tests",
        .root_module = b.createModule(.{ .root_source_file = b.path("test/fixture.zig"), .target = target, .optimize = optimize, .link_libc = true }),
        .test_runner = test_runner,
    });
    fixture_tests.root_module.addOptions("fixture_paths", fixture_paths);
    const fixture_step = b.step("test-fixture", "Run the installer, extension package and UI API tests");
    const fixture_shards: usize = if (filter != null) 1 else 4;
    for (0..fixture_shards) |shard_index| {
        const run_fixture_tests = b.addRunArtifact(fixture_tests);
        run_fixture_tests.setCwd(b.path("."));
        if (filter) |f| run_fixture_tests.addArg(b.fmt("--filter={s}", .{f}));
        if (fixture_shards > 1) run_fixture_tests.addArg(b.fmt("--shard={d}/{d}", .{ shard_index, fixture_shards }));
        // The UI API test compiles programs against src/ui.zig, and the installer packs these.
        run_fixture_tests.addFileInput(b.path("src/ui.zig"));
        for ([_][]const u8{ "res/Info.plist", "res/AppIcon.icns", "res/Origami.entitlements" }) |input| run_fixture_tests.addFileInput(b.path(input));
        test_step.dependOn(&run_fixture_tests.step);
        fixture_step.dependOn(&run_fixture_tests.step);
    }

    // The JavaScript suites, in a hidden web view the fixture opens.
    const ui_checks = addJavaScriptSuite(b, fixture, "internal/ui/test.js", &.{ "res/internal", "test/internal/ui" });
    b.step("test-ui", "Run internal-page UI and bridge-client tests").dependOn(&ui_checks.step);
    const agent_checks = addJavaScriptSuite(b, fixture, "agent/test.js", &.{ "res/agent", "test/agent" });

    // The extension runtime in a real WebKit extension controller. With
    // `zig build test-extensions -- --tap` it also records the test's own sound.
    const runtime = addObjcProgram(b, target, sdk, "origami-extension-runtime", &.{ "test/extensions/runtime.m", "src/extension_package.m", "src/extension_patterns.m", "src/extension_diagnostics.m" }, &.{ "AppKit", "WebKit", "Security", "ImageIO", "UniformTypeIdentifiers", "CoreAudio" }, &.{ "-fobjc-arc", "-fblocks" });
    const run_runtime = b.addRunArtifact(fixture);
    run_runtime.setCwd(b.path("."));
    run_runtime.addArg("extension-runtime");
    run_runtime.addArtifactArg(runtime);
    run_runtime.addPassthruArgs();
    run_runtime.addFileInput(b.path("src/extensions_runtime.m"));
    run_runtime.addFileInput(b.path("src/extension_compat.js"));
    addDirectoryInputs(b, run_runtime, "test/extensions/fixture");
    const extension_step = b.step("test-extensions", "Run WebExtension package, runtime, and compatibility checks");
    extension_step.dependOn(&run_runtime.step);
    extension_step.dependOn(fixture_step);

    if (filter == null) {
        test_step.dependOn(&ui_checks.step);
        test_step.dependOn(&agent_checks.step);
        test_step.dependOn(&run_runtime.step);
    }

    const lanes = .{
        .{ "test-services", "Run internal page service and route tests", &.{ "internal history", "bookmark", "settings mutations", "internal routes", "extension requests" } },
        .{ "test-internal", "Run actual WebKit internal page integration tests", &.{ "internal host", "internal pages" } },
        .{ "test-agent", "Run agent server, HTTP bridge and chat tab tests", &.{"agent"} },
    };
    inline for (lanes) |lane| {
        const run_selected = addNativeTestRun(b, tests, .{
            .filters = lane[2],
            .snapshot = snapshot,
        });
        const lane_step = b.step(lane[0], lane[1]);
        lane_step.dependOn(&run_selected.step);
        if (comptime std.mem.eql(u8, lane[0], "test-agent")) lane_step.dependOn(&agent_checks.step);
    }
    addUpdateTlds(b);
    // Without requesting an emitted binary, this checks semantics without LLVM code generation.
    const check = b.addExecutable(.{ .name = "origami-check", .root_module = app.root_module });
    const check_step = b.step("check", "Check the application and its tests without generating a binary");
    check_step.dependOn(&check.step);
    // A filtered test run never analyses the tests it skips; this analyses all of them.
    const check_tests = b.addTest(.{ .name = "origami-check-tests", .root_module = tests.root_module });
    check_step.dependOn(&check_tests.step);
    check_step.dependOn(&b.addExecutable(.{ .name = "origami-test-fixture-check", .root_module = fixture.root_module }).step);
    check_step.dependOn(&b.addTest(.{ .name = "origami-fixture-tests-check", .root_module = fixture_tests.root_module }).step);
}

const NativeTestRunOptions = struct {
    filters: []const []const u8 = &.{},
    shard_index: usize = 0,
    shard_count: usize = 1,
    update_tab_snapshots: bool = false,
    visible_tests: bool = false,
    snapshot: ?[]const u8 = null,
    tab_snapshots: ?[]const u8 = null,
};

fn addNativeTestRun(b: *std.Build, tests: *std.Build.Step.Compile, opts: NativeTestRunOptions) *std.Build.Step.Run {
    const run = b.addRunArtifact(tests);
    run.setCwd(b.path("."));
    for (opts.filters) |f| run.addArg(b.fmt("--filter={s}", .{f}));
    if (opts.shard_count > 1) run.addArg(b.fmt("--shard={d}/{d}", .{ opts.shard_index, opts.shard_count }));
    if (opts.update_tab_snapshots) {
        run.setEnvironmentVariable("ORIGAMI_UPDATE_TAB_SNAPSHOTS", "1");
        run.has_side_effects = true;
    } else {
        run.removeEnvironmentVariable("ORIGAMI_UPDATE_TAB_SNAPSHOTS");
        // Baseline-only edits must invalidate Zig's cached native test result.
        for ([_][]const u8{ "dark", "light" }) |appearance| {
            for ([_][]const u8{ "24-tabs", "2-tabs-680pt", "2-tabs-1180pt", "4-tabs-680pt", "4-tabs-1180pt", "12-tabs-680pt", "12-tabs-1180pt", "favicon-loading", "favicon-loaded", "favicon-loading-inactive", "favicon-loading-filled", "tab-drag-ghost", "trails", "trails-hover", "trails-folded", "trail-colors", "tab-colors" }) |name| {
                run.addFileInput(b.path(b.fmt("test/snapshots/tabs/{s}-{s}.png", .{ appearance, name })));
            }
        }
    }
    run.addFileInput(b.path("test/fixtures/playback.mp4"));
    if (opts.visible_tests) {
        run.setEnvironmentVariable("ORIGAMI_VISIBLE_TESTS", "1");
        run.has_side_effects = true;
    } else run.removeEnvironmentVariable("ORIGAMI_VISIBLE_TESTS");
    if (opts.snapshot) |path| {
        run.setEnvironmentVariable("ORIGAMI_SNAPSHOT", path);
        run.has_side_effects = true;
    } else run.removeEnvironmentVariable("ORIGAMI_SNAPSHOT");
    if (opts.tab_snapshots) |path| {
        run.setEnvironmentVariable("ORIGAMI_TAB_SNAPSHOTS", path);
        run.has_side_effects = true;
    } else run.removeEnvironmentVariable("ORIGAMI_TAB_SNAPSHOTS");
    if (b.graph.environ_map.get("ORIGAMI_TEST_TIMINGS")) |path| {
        run.addArg(b.fmt("--timings={s}", .{path}));
        run.has_side_effects = true;
    }
    return run;
}

/// Runs a JavaScript suite (a path under test/) with the fixture. Like every
/// run without outputs it runs each time; `inputs` are the files it reads.
fn addJavaScriptSuite(b: *std.Build, fixture: *std.Build.Step.Compile, suite: []const u8, inputs: []const []const u8) *std.Build.Step.Run {
    const run = b.addRunArtifact(fixture);
    run.setCwd(b.path("."));
    run.addArgs(&.{ "js", suite });
    for ([_][]const u8{ "test/harness.js", "test/runner.html" }) |input| run.addFileInput(b.path(input));
    for (inputs) |input| addDirectoryInputs(b, run, input);
    return run;
}

/// Every file under `directory`, so that changing one reruns `run`.
fn addDirectoryInputs(b: *std.Build, run: *std.Build.Step.Run, directory: []const u8) void {
    var dir = b.root.openDir(b.graph.io, directory, .{ .iterate = true }) catch @panic(directory);
    defer dir.close(b.graph.io);
    var walker = dir.walk(b.allocator) catch @panic("out of memory");
    defer walker.deinit();
    while (walker.next(b.graph.io) catch @panic(directory)) |entry| {
        if (entry.kind == .file) run.addFileInput(b.path(b.pathJoin(&.{ directory, entry.path })));
    }
}

/// A test program in Objective-C, against the macOS SDK. Built as clang
/// builds by default, unoptimized and without sanitizers: the extension
/// runtime test's timing checks were written against that.
fn addObjcProgram(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    sdk: []const u8,
    name: []const u8,
    sources: []const []const u8,
    frameworks: []const []const u8,
    flags: []const []const u8,
) *std.Build.Step.Compile {
    const m = b.createModule(.{ .target = target, .optimize = .debug, .sanitize_c = .off, .link_libc = true });
    m.addSystemIncludePath(.{ .cwd_relative = b.fmt("{s}/usr/include", .{sdk}) });
    m.addLibraryPath(.{ .cwd_relative = b.fmt("{s}/usr/lib", .{sdk}) });
    m.addFrameworkPath(.{ .cwd_relative = b.fmt("{s}/System/Library/Frameworks", .{sdk}) });
    for (frameworks) |framework| m.linkFramework(framework, .{});
    m.linkSystemLibrary("z", .{});
    m.linkSystemLibrary("objc", .{});
    for (sources) |source| m.addCSourceFile(.{ .file = b.path(source), .flags = flags });
    return b.addExecutable(.{ .name = name, .root_module = m });
}

fn optimizeOption(b: *std.Build) std.builtin.Optimize {
    return b.option(std.builtin.Optimize, "optimize", "Optimization mode (default: safe; use debug for development)") orelse switch (b.graph.release_mode) {
        .off, .any => .safe,
        .fast => .fast,
        .safe => .safe,
        .small => .small,
    };
}

fn nativeModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    sdk: []const u8,
    rui_module: *std.Build.Module,
    kind: enum { bundle, standalone, tests },
) *std.Build.Module {
    const source = if (kind == .tests) "src/tests.zig" else "src/main.zig";
    const m = b.createModule(.{ .root_source_file = b.path(source), .target = target, .optimize = optimize, .link_libc = true });
    const options = b.addOptions();
    options.addOption(bool, "bundle_icons", kind == .bundle);
    m.addOptions("build_options", options);
    m.addImport("rui", rui_module);
    m.addSystemIncludePath(.{ .cwd_relative = b.fmt("{s}/usr/include", .{sdk}) });
    m.addLibraryPath(.{ .cwd_relative = b.fmt("{s}/usr/lib", .{sdk}) });
    m.addFrameworkPath(.{ .cwd_relative = b.fmt("{s}/System/Library/Frameworks", .{sdk}) });
    m.linkFramework("AppKit", .{});
    m.linkFramework("Foundation", .{});
    m.linkFramework("WebKit", .{});
    m.linkFramework("QuartzCore", .{});
    m.linkFramework("CoreGraphics", .{});
    m.linkFramework("ImageIO", .{});
    m.linkFramework("CoreAudio", .{});
    m.linkFramework("UniformTypeIdentifiers", .{ .needed = true });
    m.linkFramework("AuthenticationServices", .{});
    m.linkFramework("CoreBluetooth", .{});
    m.linkFramework("CoreLocation", .{});
    m.linkFramework("CoreImage", .{});
    m.linkFramework("Security", .{});
    m.linkSystemLibrary("z", .{});
    m.linkSystemLibrary("objc", .{});
    m.linkSystemLibrary("sqlite3", .{});
    m.addAnonymousImport("internal_assets", .{ .root_source_file = b.path("res/internal/assets.zig") });
    m.addAnonymousImport("app_icons", .{ .root_source_file = b.path("res/app_icons.zig") });
    m.addAnonymousImport("agent_assets", .{ .root_source_file = b.path("res/agent/assets.zig") });
    m.addCSourceFile(.{ .file = b.path("src/agent_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/extensions_runtime.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/extension_diagnostics.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/extension_package.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/extension_patterns.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/internal_pages_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/browser_documents.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/blocks.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/geolocation.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/activity_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/observations.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/web_zoom.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/web_transient_ui.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/tab_drag.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/tab_color.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/sidebar_cut.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/ui_callbacks.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/appearance_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/favicon_bridge.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/webauthn_bridge.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/passkeys_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/default_browser.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/app_links.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/fido_zlib.c"), .flags = &.{} });
    return m;
}

/// Manual, networked step: refreshes the checked-in TLD table the omnibox uses
/// to tell "example.com" from "std.Io.Writer". Never part of a normal build.
fn addUpdateTlds(b: *std.Build) void {
    const fetch = b.addSystemCommand(&.{ "/usr/bin/curl", "--fail", "--silent", "--show-error", "--location", "https://data.iana.org/TLD/tlds-alpha-by-domain.txt" });
    fetch.has_side_effects = true;
    const generator = b.addExecutable(.{
        .name = "origami-tlds",
        .root_module = b.createModule(.{ .root_source_file = b.path("lib/tlds.zig"), .target = b.graph.host, .optimize = .fast }),
    });
    const generate = b.addRunArtifact(generator);
    generate.addFileArg(fetch.captureStdOut(.{ .basename = "tlds-alpha-by-domain.txt" }));
    const table = generate.addOutputFileArg("tlds.zig");
    const update = b.addUpdateSourceFiles();
    update.addCopyFileToSource(table, "src/tlds.zig");
    b.step("update-tlds", "Download IANA's TLD list and regenerate src/tlds.zig").dependOn(&update.step);
}

const Bundle = struct {
    sign: *std.Build.Step.Run,
    install: *std.Build.Step.Run,
    packager: *std.Build.Step.Compile,
};

fn addBundle(b: *std.Build, app: *std.Build.Step.Compile) Bundle {
    const env = &b.graph.environ_map;
    const default_path = b.pathJoin(&.{ env.get("HOME") orelse @panic("HOME is required for the default app location"), "Applications", "Origami.app" });
    const destination = b.option([]const u8, "bundle-dir", "Installed app path (default: ~/Applications/Origami.app)") orelse env.get("ORIGAMI_BUNDLE_DIRECTORY") orelse default_path;
    const identity = b.option([]const u8, "sign-identity", "Signing identity; '-' for ad hoc (default: kbdcmd-dev if available)") orelse env.get("SIGN_IDENTITY") orelse defaultIdentity(b);
    const packager = b.addExecutable(.{
        .name = "origami-package",
        .root_module = b.createModule(.{ .root_source_file = b.path("lib/package.zig"), .target = b.graph.host, .optimize = .fast, .link_libc = true }),
    });
    const files = b.addWriteFiles();
    _ = files.addCopyFile(app.getEmittedBin(), "Contents/MacOS/Origami");
    _ = files.addCopyFile(b.path("res/Info.plist"), "Contents/Info.plist");
    _ = files.addCopyFile(b.path("res/AppIcon.icns"), "Contents/Resources/AppIcon.icns");
    for (std.enums.values(@import("res/app_icons.zig").Icon)) |icon| {
        if (icon == .classic) continue;
        const name = @tagName(icon);
        _ = files.addCopyFile(b.path(b.fmt("res/icons/{s}.webp", .{name})), b.fmt("Contents/Resources/AppIcons/{s}.webp", .{name}));
    }
    _ = files.addCopyFile(b.path("src/unicode/LICENSE.txt"), "Contents/Resources/Unicode-LICENSE.txt");
    for ([_][]const u8{ "settings/index.html", "settings/page.js", "history/index.html", "history/page.js", "extensions/index.html", "extensions/page.js", "bookmarks/index.html", "bookmarks/page.js", "shared/client.js", "shared/style.css" }) |asset| {
        _ = files.addCopyFile(b.path(b.fmt("res/internal/{s}", .{asset})), b.fmt("Contents/Resources/internal/{s}", .{asset}));
    }
    for ([_][]const u8{ "server/index.html", "server/main.js", "server/server.js", "server/http.js", "server/router.js", "server/chats.js", "server/processes.js", "server/jsonrpc.js", "server/harness/index.js", "server/harness/codex.js", "ui/index.html", "ui/chat.css", "ui/chat.js", "ui/api.js", "ui/markdown.js", "ui/icon.svg" }) |asset| {
        _ = files.addCopyFile(b.path(b.fmt("res/agent/{s}", .{asset})), b.fmt("Contents/Resources/agent/{s}", .{asset}));
    }
    _ = files.add("Contents/PkgInfo", "APPL????");

    const sign = b.addRunArtifact(packager);
    sign.setEnvironmentVariable("PROVISIONING_PROFILE", env.get("PROVISIONING_PROFILE") orelse "");
    sign.addArg("sign");
    sign.addDirectoryArg(files.getDirectory());
    sign.addFileArg(b.path("res/Origami.entitlements"));
    sign.addArg(identity);
    const artifact = sign.addOutputDirectoryArg("Origami.app");
    sign.addFileArg(.{ .cwd_relative = "/usr/bin/codesign" });
    b.addNamedLazyPath("Origami.app", artifact);

    const install = b.addRunArtifact(packager);
    install.setCwd(b.path("."));
    install.addArg("publish");
    install.addDirectoryArg(artifact);
    install.addArg(destination);
    install.addFileArg(.{ .cwd_relative = "/usr/bin/codesign" });
    // The destination is outside the build cache and can be changed independently.
    install.has_side_effects = true;
    return .{ .sign = sign, .install = install, .packager = packager };
}

fn defaultIdentity(b: *std.Build) []const u8 {
    // Resolve to the certificate hash so replacing the development certificate
    // invalidates the signed artifact, even when its display name stays the same.
    const output = b.run(&.{ "/usr/bin/security", "find-identity", "-v", "-p", "codesigning" });
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, "\"kbdcmd-dev\"") == null) continue;
        var fields = std.mem.tokenizeAny(u8, line, " \t");
        _ = fields.next();
        return fields.next() orelse "-";
    }
    return "-";
}
