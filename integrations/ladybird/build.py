#!/usr/bin/env python3
"""Build the pinned native Ladybird engine and Broder's embedding bridge."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

BRIDGE = Path(__file__).resolve().parent
ROOT = BRIDGE.parent.parent
REVISION = (BRIDGE / "revision.txt").read_text().strip()


def run(*args, cwd=None, env=None):
    subprocess.run([str(a) for a in args], cwd=cwd, env=env, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=ROOT / ".build/ladybird")
    parser.add_argument("--jobs", type=int, default=min(8, os.cpu_count() or 2))
    parser.add_argument("--smoke", action="store_true", help="Run native integration checks with a temporary profile")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("The Ladybird AppKit bridge requires macOS")
    for tool in ("git", "cmake", "ninja", "pkg-config", "autoconf", "automake", "nasm"):
        if not shutil.which(tool):
            parser.error(f"Missing prerequisite: {tool}; see integrations/ladybird/README.md")
    if args.smoke and not shutil.which("zig"):
        parser.error("--smoke requires Zig for Broder's native tab integration test")
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    source = args.source.resolve()
    if not source.exists():
        run("git", "init", source)
        run("git", "-C", source, "fetch", "--depth=1", "https://github.com/LadybirdBrowser/ladybird.git", REVISION)
        run("git", "-C", source, "checkout", "--detach", "FETCH_HEAD")
    actual = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
    if actual != REVISION:
        parser.error(f"Expected Ladybird {REVISION}; found {actual}. Use a separate checkout.")
    env = os.environ.copy()
    env["VCPKG_ROOT"] = str(source / "Build/vcpkg-release")
    env["VCPKG_MAX_CONCURRENCY"] = str(args.jobs)
    run(sys.executable, source / "Meta/ladybird.py", "vcpkg", "--jobs", args.jobs, cwd=source, env=env)
    build = source / "Build/release"
    run("cmake", "--preset", "Release", "-S", source, "-B", build,
        "-DCMAKE_C_COMPILER=/usr/bin/clang", "-DCMAKE_CXX_COMPILER=/usr/bin/clang++",
        "-DLADYBIRD_GUI_FRAMEWORK=AppKit", "-DBUILD_TESTING=OFF", "-DENABLE_LAGOM_CCACHE=OFF",
        "-DENABLE_LTO_FOR_RELEASE=OFF",
        f"-DCMAKE_PROJECT_INCLUDE={BRIDGE / 'include.cmake'}",
        f"-DBRODER_LADYBIRD_BRIDGE={BRIDGE}", cwd=source, env=env)
    run("cmake", "--build", build, "--target", "ladybird", "broder_ladybird", "--parallel", args.jobs, env=env)
    if args.smoke:
        smoke = build / "broder/smoke"
        run("/usr/bin/clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit", BRIDGE / "smoke.m", "-o", smoke)
        with tempfile.TemporaryDirectory(prefix="broder-ladybird-smoke-") as profile:
            run(smoke, build / "broder/libbroder_ladybird.dylib", build / "bin/Ladybird.app/Contents/MacOS/Ladybird", profile)
        with tempfile.TemporaryDirectory(prefix="broder-ladybird-tabs-") as profile:
            run("zig", "build", "test", "-Doptimize=debug", "-Dtest-filter=Engine Ladybird",
                f"-Dladybird-source={source}", f"-Dladybird-test-profile={profile}", cwd=ROOT, env=env)
    print(f"\nBRODER_LADYBIRD_LIBRARY={build / 'broder/libbroder_ladybird.dylib'}")
    print(f"BRODER_LADYBIRD_EXECUTABLE={build / 'bin/Ladybird.app/Contents/MacOS/Ladybird'}")


if __name__ == "__main__":
    main()
