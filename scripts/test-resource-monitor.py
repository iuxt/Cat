#!/usr/bin/env python3
"""Run the menu, popup and settings check on a logged-in macOS desktop.

Pass the Xcode products directory after building Cat. The probe briefly displays
its own six status items and panels. It uses the frameworks embedded in Cat.app,
a disposable bundle identifier and fresh preferences, with external probes off.

Use --benchmark after the products path for isolated, optimized performance runs.
Use idle or idle-sensors to measure wakeups without the main queue latency timer.
"""
import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", nargs="?", type=Path)
    parser.add_argument("app", nargs="?", type=Path)
    modules = ["CPU", "RAM", "Network", "Disk", "GPU", "Sensors"]
    cases = [
        "off", "default", "default-sensors", "idle", "idle-sensors", "popup-CPU", "all", "details", "toggle", "history",
        *modules, *["detail-" + m for m in modules],
        "detail-RAM-5s", "detail-RAM-hidden", "detail-RAM-combined", "load-detail-RAM",
        "ram-list", "ram-list-combined", "cpu-list", "disk-list", "network-list",
        "load-off", "load-default", "load-all", "load-details",
    ]
    parser.add_argument("--benchmark", nargs="+", choices=cases, metavar="CASE",
                        help="Emit one JSON result per fresh process. Cases include " + ", ".join(cases))
    parser.add_argument("--seconds", type=int, default=35,
                        help="Measurement window after warmup. History always simulates 48 hours")
    parser.add_argument("--rounds", type=int, default=1, help="Repeat cases in alternating order")
    args = parser.parse_args()
    if args.seconds < 1 or args.rounds < 1:
        parser.error("--seconds and --rounds must be positive")
    default_products = (".build/monitor-perf/Build/Products/Release" if args.benchmark
                        else ".build/cat-tests/Build/Products/Debug")
    products = args.products.resolve() if args.products else ROOT / default_products
    app = args.app.resolve() if args.app else products / "Cat.app"
    frameworks = app / "Contents/Frameworks"
    if not (frameworks / "Kit.framework").is_dir():
        sys.exit(f"Build Cat first. No monitor frameworks in {frameworks}")
    (ROOT / ".build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="monitor-test-", dir=ROOT / ".build") as folder:
        contents = Path(folder) / "MonitorProbe.app/Contents"
        binary = contents / "MacOS/MonitorProbe"
        binary.parent.mkdir(parents=True)
        (contents / "Resources/zh-Hans.lproj").mkdir(parents=True)
        shutil.copyfile(app / "Contents/Resources/zh-Hans.lproj/Localizable.strings",
                        contents / "Resources/zh-Hans.lproj/Localizable.strings")
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": binary.name,
            "CFBundleIdentifier": f"iuxt.cat.monitortest.{uuid.uuid4().hex}",
            "CFBundlePackageType": "APPL", "LSUIElement": True,
        }))
        benchmark_args = [
            "-O", "-whole-module-optimization", "-D", "MONITOR_BENCHMARK",
            "Cat/Features/Checksum/ChecksumService.swift", "scripts/fixtures/MonitorBenchmark.swift",
        ] if args.benchmark else []
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-default-isolation", "MainActor",
            "-F", products, "-Xlinker", "-rpath", "-Xlinker", frameworks,
            "Cat/Features/ResourceMonitor/ResourceMonitorService.swift",
            "Shared/Localization/AppLocalization.swift", "Cat/UI/Components/CatPanels.swift",
            "Cat/Settings/Components/SettingsComponents.swift", "Cat/Settings/ResourceMonitor/ResourceMonitorPreview.swift",
            "Cat/Settings/ResourceMonitor/ResourceMonitorSettingsView.swift",
            *benchmark_args, "scripts/fixtures/MonitorProbe.swift", "-o", binary,
        ], check=True, cwd=ROOT)
        command = [binary, "-AppleLanguages", "(zh-Hans)"]
        env = {**os.environ, "LLVM_PROFILE_FILE": str(Path(folder) / "monitor.profraw")}
        if not args.benchmark:
            subprocess.run(command, check=True, cwd=folder, timeout=90, env=env)
            return
        for index in range(args.rounds):
            for case in (reversed(args.benchmark) if index % 2 else args.benchmark):
                subprocess.run([*command, "--benchmark", case, str(args.seconds)], check=True,
                               cwd=folder, timeout=args.seconds + 60, env=env)


if __name__ == "__main__":
    main()
