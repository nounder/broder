const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = optimizeOption(b);
    const strip = b.option(bool, "strip", "Omit debug information (faster optimized builds; reduced crash diagnostics)") orelse false;
    const llvm = b.option(bool, "llvm", "Use LLVM code generation (false is experimental on macOS ARM64)");
    const sdk = std.mem.trim(u8, b.run(&.{ "xcrun", "--sdk", "macosx", "--show-sdk-path" }), "\r\n ");

    // Explicit opt-in: ordinary Broder builds neither fetch nor link Ladybird.
    const ladybird = b.addSystemCommand(&.{ "python3", "integrations/ladybird/build.py", "--smoke" });
    ladybird.setCwd(b.path("."));
    ladybird.has_side_effects = true;
    const ladybird_source = b.option([]const u8, "ladybird-source", "Existing checkout at integrations/ladybird/revision.txt") orelse ".build/ladybird";
    ladybird.addArgs(&.{ "--source", ladybird_source });
    if (b.option(u32, "ladybird-jobs", "Parallel jobs for the optional Ladybird build")) |jobs| ladybird.addArgs(&.{ "--jobs", b.fmt("{d}", .{jobs}) });
    b.step("ladybird", "Build and smoke-test the optional native Ladybird engine").dependOn(&ladybird.step);

    const app = b.addExecutable(.{ .name = "broder", .root_module = nativeModule(b, target, optimize, sdk, "src/main.zig") });
    app.root_module.strip = strip;
    app.use_llvm = llvm;
    const bundle = addBundle(b, app);
    b.getInstallStep().dependOn(&bundle.install.step);
    b.step("bundle", "Build the cached signed Broder.app artifact without installing").dependOn(&bundle.sign.step);
    const executable = b.addInstallArtifact(app, .{});
    b.step("exe", "Build just the executable in zig-out/bin").dependOn(&executable.step);

    const run = b.addSystemCommand(&.{ "open", bundle.destination });
    run.setCwd(b.path("."));
    run.step.dependOn(&bundle.install.step);
    b.step("run", "Install and open Broder.app").dependOn(&run.step);
    const filter = b.option([]const u8, "test-filter", "Run native tests matching this name");
    const tests = b.addTest(.{ .root_module = nativeModule(b, target, optimize, sdk, "src/tests.zig"), .filters = if (filter) |f| &.{f} else &.{} });
    tests.root_module.addAnonymousImport("fido_vectors", .{ .root_source_file = b.path("test/fido_vectors.zig") });
    tests.root_module.strip = strip;
    tests.use_llvm = llvm;
    tests.root_module.addCSourceFile(.{ .file = b.path("test/native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    tests.root_module.addCSourceFile(.{ .file = b.path("test/permissions.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    tests.root_module.addCSourceFile(.{ .file = b.path("test/drag_artifacts.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    tests.root_module.addCSourceFile(.{ .file = b.path("test/fido_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    tests.root_module.addCSourceFile(.{ .file = b.path("test/tab_snapshots.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    const run_tests = b.addRunArtifact(tests);
    run_tests.setCwd(b.path("."));
    if (b.option([]const u8, "ladybird-test-profile", "Throwaway profile for native Ladybird integration tests")) |profile| {
        const runtime = b.pathResolve(&.{ladybird_source});
        run_tests.has_side_effects = true; // The external runtime can change independently of Zig's cache.
        run_tests.setEnvironmentVariable("BRODER_ENGINE", "ladybird");
        run_tests.setEnvironmentVariable("BRODER_LADYBIRD_TEST_PROFILE", b.pathResolve(&.{profile}));
        run_tests.setEnvironmentVariable("BRODER_LADYBIRD_LIBRARY", b.pathJoin(&.{ runtime, "Build/release/broder/libbroder_ladybird.dylib" }));
        run_tests.setEnvironmentVariable("BRODER_LADYBIRD_EXECUTABLE", b.pathJoin(&.{ runtime, "Build/release/bin/Ladybird.app/Contents/MacOS/Ladybird" }));
    } else run_tests.removeEnvironmentVariable("BRODER_LADYBIRD_TEST_PROFILE");
    if (b.option(bool, "update-tab-snapshots", "Update the checked-in native tab screenshot baselines") orelse false) {
        run_tests.setEnvironmentVariable("BRODER_UPDATE_TAB_SNAPSHOTS", "1");
        run_tests.has_side_effects = true;
    } else {
        run_tests.removeEnvironmentVariable("BRODER_UPDATE_TAB_SNAPSHOTS");
        // Baseline-only edits must invalidate Zig's cached native test result.
        for ([_][]const u8{ "dark", "light" }) |appearance| {
            for ([_][]const u8{ "24-tabs", "2-tabs-680pt", "2-tabs-1180pt", "4-tabs-680pt", "4-tabs-1180pt", "12-tabs-680pt", "12-tabs-1180pt", "favicon-loading", "favicon-loaded", "favicon-loading-inactive", "favicon-loading-filled", "tab-drag-ghost" }) |name| {
                run_tests.addFileInput(b.path(b.fmt("test/snapshots/tabs/{s}-{s}.png", .{ appearance, name })));
            }
        }
    }
    run_tests.addFileInput(b.path("test/fixtures/browser-server.py"));
    if (b.option(bool, "visible-tests", "Show test windows on the desktop (default: hidden)") orelse false) {
        run_tests.setEnvironmentVariable("BRODER_VISIBLE_TESTS", "1");
        run_tests.has_side_effects = true;
    } else run_tests.removeEnvironmentVariable("BRODER_VISIBLE_TESTS");
    if (b.option([]const u8, "snapshot", "Save a native test-window PNG")) |path| {
        run_tests.setEnvironmentVariable("BRODER_SNAPSHOT", path);
        run_tests.has_side_effects = true;
    }
    if (b.option([]const u8, "tab-snapshots", "Directory for native fitting, insertion, and loading tab PNGs in light and dark appearances")) |path| {
        run_tests.setEnvironmentVariable("BRODER_TAB_SNAPSHOTS", path);
        run_tests.has_side_effects = true;
    }
    if (b.option([]const u8, "selection-snapshots", "Directory for native selected-tab design previews")) |path| {
        run_tests.setEnvironmentVariable("BRODER_SELECTION_SNAPSHOTS", path);
        run_tests.has_side_effects = true;
    }
    if (b.option([]const u8, "drag-snapshots", "Directory for drag-stage screenshots and comparison reports")) |path| {
        run_tests.setEnvironmentVariable("BRODER_DRAG_SNAPSHOTS", path);
        run_tests.setEnvironmentVariable("BRODER_DRAG_REPORT_TEMPLATE", "test/drag_artifacts.html");
        run_tests.setCwd(b.path("."));
        run_tests.has_side_effects = true;
    } else run_tests.removeEnvironmentVariable("BRODER_DRAG_SNAPSHOTS");
    if (b.option(bool, "palette-benchmark", "Measure live palette filtering and drawing") orelse false) {
        run_tests.setEnvironmentVariable("BRODER_PALETTE_BENCHMARK", "1");
        run_tests.has_side_effects = true;
    }
    const test_step = b.step("test", "Run hidden native, UI API, and signed installer tests");
    test_step.dependOn(&run_tests.step);
    const api_checks = b.addSystemCommand(&.{ "python3", "test/test_ui_compile.py" });
    api_checks.setCwd(b.path("."));
    api_checks.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    test_step.dependOn(&api_checks.step);
    const installer_checks = b.addSystemCommand(&.{ "python3", "test/test_bundle.py" });
    installer_checks.addFileArg(bundle.packager.getEmittedBin());
    installer_checks.setCwd(b.path("."));
    test_step.dependOn(&installer_checks.step);
    // Without requesting an emitted binary, this checks semantics without LLVM code generation.
    const check = b.addExecutable(.{ .name = "broder-check", .root_module = app.root_module });
    check.use_llvm = llvm;
    b.step("check", "Check the application without generating a binary").dependOn(&check.step);
}

fn optimizeOption(b: *std.Build) std.builtin.Optimize {
    return b.option(std.builtin.Optimize, "optimize", "Optimization mode (default: fast; use debug for development)") orelse switch (b.graph.release_mode) {
        .off, .any, .fast => .fast,
        .safe => .safe,
        .small => .small,
    };
}

fn nativeModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.Optimize, sdk: []const u8, source: []const u8) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path(source), .target = target, .optimize = optimize, .link_libc = true });
    const abi = b.addTranslateC(.{ .root_source_file = b.path("integrations/ladybird/broder_ladybird.h"), .target = target, .optimize = optimize });
    abi.addSystemIncludePath(.{ .cwd_relative = b.fmt("{s}/usr/include", .{sdk}) });
    m.addImport("ladybird_abi", abi.createModule());
    m.addSystemIncludePath(.{ .cwd_relative = b.fmt("{s}/usr/include", .{sdk}) });
    m.addLibraryPath(.{ .cwd_relative = b.fmt("{s}/usr/lib", .{sdk}) });
    m.addFrameworkPath(.{ .cwd_relative = b.fmt("{s}/System/Library/Frameworks", .{sdk}) });
    m.linkFramework("AppKit", .{});
    m.linkFramework("Foundation", .{});
    m.linkFramework("WebKit", .{});
    m.linkFramework("QuartzCore", .{});
    m.linkFramework("CoreGraphics", .{});
    m.linkFramework("ImageIO", .{});
    m.linkFramework("UniformTypeIdentifiers", .{ .needed = true });
    m.linkFramework("AuthenticationServices", .{});
    m.linkFramework("CoreBluetooth", .{});
    m.linkFramework("CoreLocation", .{});
    m.linkFramework("CoreImage", .{});
    m.linkFramework("Security", .{});
    m.linkSystemLibrary("z", .{});
    m.linkSystemLibrary("objc", .{});
    m.linkSystemLibrary("sqlite3", .{});
    m.addCSourceFile(.{ .file = b.path("src/blocks.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/geolocation.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/observations.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/web_zoom.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/tab_drag.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/ui_callbacks.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/favicon_bridge.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/webauthn_bridge.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/passkeys_native.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/default_browser.m"), .flags = &.{ "-fobjc-arc", "-fblocks" } });
    m.addCSourceFile(.{ .file = b.path("src/fido_zlib.c"), .flags = &.{} });
    return m;
}

const Bundle = struct {
    artifact: std.Build.LazyPath,
    sign: *std.Build.Step.Run,
    install: *std.Build.Step.Run,
    packager: *std.Build.Step.Compile,
    destination: []const u8,
};

fn addBundle(b: *std.Build, app: *std.Build.Step.Compile) Bundle {
    const env = &b.graph.environ_map;
    const default_path = b.pathJoin(&.{ env.get("HOME") orelse @panic("HOME is required for the default app location"), "Applications", "Broder.app" });
    const destination = b.option([]const u8, "bundle-dir", "Installed app path (default: ~/Applications/Broder.app)") orelse env.get("BRODER_BUNDLE_DIRECTORY") orelse default_path;
    const identity = b.option([]const u8, "sign-identity", "Signing identity; '-' for ad hoc (default: kbdcmd-dev if available)") orelse env.get("SIGN_IDENTITY") orelse defaultIdentity(b);
    const packager = b.addExecutable(.{
        .name = "broder-package",
        .root_module = b.createModule(.{ .root_source_file = b.path("build/package.zig"), .target = b.graph.host, .optimize = .fast, .link_libc = true }),
    });
    const files = b.addWriteFiles();
    _ = files.addCopyFile(app.getEmittedBin(), "Contents/MacOS/Broder");
    _ = files.addCopyFile(b.path("resources/Info.plist"), "Contents/Info.plist");
    _ = files.addCopyFile(b.path("resources/AppIcon.icns"), "Contents/Resources/AppIcon.icns");
    _ = files.addCopyFile(b.path("src/unicode/LICENSE.txt"), "Contents/Resources/Unicode-LICENSE.txt");
    _ = files.add("Contents/PkgInfo", "APPL????");

    const sign = b.addRunArtifact(packager);
    sign.setEnvironmentVariable("PROVISIONING_PROFILE", env.get("PROVISIONING_PROFILE") orelse "");
    sign.addArg("sign");
    sign.addDirectoryArg(files.getDirectory());
    sign.addFileArg(b.path("resources/Broder.entitlements"));
    sign.addArg(identity);
    const artifact = sign.addOutputDirectoryArg("Broder.app");
    sign.addFileArg(.{ .cwd_relative = "/usr/bin/codesign" });
    b.addNamedLazyPath("Broder.app", artifact);

    const install = b.addRunArtifact(packager);
    install.setCwd(b.path("."));
    install.addArg("publish");
    install.addDirectoryArg(artifact);
    install.addArg(destination);
    install.addFileArg(.{ .cwd_relative = "/usr/bin/codesign" });
    // The destination is outside the build cache and can be changed independently.
    install.has_side_effects = true;
    return .{ .artifact = artifact, .sign = sign, .install = install, .packager = packager, .destination = destination };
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
