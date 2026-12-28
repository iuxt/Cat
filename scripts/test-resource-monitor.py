#!/usr/bin/env python3
"""Run the menu, popup and settings check on a logged-in macOS desktop.

Pass the Xcode products directory after building Cat. The probe briefly displays
its own four status items and panels. It uses the frameworks embedded in Cat.app,
a disposable bundle identifier and fresh preferences, with external probes off.
"""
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
    products = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / ".build/cat-tests/Build/Products/Debug"
    app = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else products / "Cat.app"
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
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-default-isolation", "MainActor",
            "-F", products, "-Xlinker", "-rpath", "-Xlinker", frameworks,
            "Cat/Features/ResourceMonitor/ResourceMonitorService.swift",
            "Cat/Features/ResourceMonitor/ResourceMonitorWindow.swift",
            "Shared/AppLocalization.swift", "Cat/Shared/CatPanels.swift",
            "Cat/Settings/SettingsComponents.swift", "Cat/Settings/ResourceMonitorPreview.swift",
            "Cat/Settings/ResourceMonitorSettingsView.swift",
            "scripts/fixtures/MonitorProbe.swift", "-o", binary,
        ], check=True, cwd=ROOT)
        subprocess.run([binary, "-AppleLanguages", "(zh-Hans)"], check=True, cwd=folder, timeout=60,
                       env={**os.environ, "LLVM_PROFILE_FILE": str(Path(folder) / "monitor.profraw")})


if __name__ == "__main__":
    main()
