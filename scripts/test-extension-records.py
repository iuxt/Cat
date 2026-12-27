#!/usr/bin/env python3
"""Check scheme cleanup without touching the user's extension registrations."""

from pathlib import Path
import plistlib
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import call, patch
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parent.parent
cleanup = runpy.run_path(str(ROOT / "scripts/clean-extension-records.py"))
EXTENSION = "Contents/PlugIns/FinderSyncExt.appex"


class ExtensionRecordTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="Cat build ")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.products = self.root / "Build/Products"
        self.app = self.products / "Debug/Cat.app"
        self.installed = self.root / "Applications/Cat.app"
        for app in (self.app, self.installed):
            (app / EXTENSION).mkdir(parents=True)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "iuxt.cat"}))
        # Never invoke the real registration tools, even if a guard regresses.
        runner = patch("subprocess.run", return_value=subprocess.CompletedProcess([], 0))
        self.run_tool = runner.start()
        self.addCleanup(runner.stop)
        query = patch("subprocess.check_output", return_value=f"+\t{self.installed / EXTENSION}\n")
        self.query = query.start()
        self.addCleanup(query.stop)

    def test_removes_only_the_build_and_its_own_extension(self):
        alias = self.root / "alias"
        alias.symlink_to(self.products)
        extension = alias / "Debug/Cat.app" / EXTENSION
        self.query.return_value += f" \t{extension}\n"
        cleanup["unregister_build_app"](self.app, False)
        self.assertEqual(self.run_tool.call_args_list, [
            call([cleanup["LSREGISTER"], "-u", self.app], capture_output=True),
            call(["/usr/bin/pluginkit", "-r", extension], check=True),
        ])

    def test_repeated_cleanup_preserves_installed_extension_and_reports_other_errors(self):
        self.run_tool.return_value = subprocess.CompletedProcess([], 1, stderr=b"failed: -10814\n")
        cleanup["unregister_build_app"](self.app, False)
        self.run_tool.assert_called_once_with([cleanup["LSREGISTER"], "-u", self.app], capture_output=True)
        self.run_tool.return_value = subprocess.CompletedProcess([], 1, stderr=b"permission denied")
        with self.assertRaises(subprocess.CalledProcessError):
            cleanup["unregister_build_app"](self.app, False)

    def test_skips_installation_symlinks_missing_products_and_other_identifiers(self):
        link = self.products / "Release"
        link.symlink_to(self.installed.parent)
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "other.app"}))
        for app in (self.installed, link / "Cat.app", self.products / "Missing/Cat.app", self.app):
            cleanup["unregister_build_app"](app, False)
        self.run_tool.assert_not_called()
        self.query.assert_not_called()

    def test_shared_schemes_supply_the_cat_host_to_cleanup(self):
        for name in ("Cat", "FinderSyncExt"):
            scheme = ET.parse(ROOT / f"Cat.xcodeproj/xcshareddata/xcschemes/{name}.xcscheme")
            actions = ["BuildAction", "LaunchAction"]
            if name == "Cat":
                actions.append("TestAction")
            for action in actions:
                with self.subTest(scheme=name, action=action):
                    content = scheme.find(f"{action}/PostActions/ExecutionAction/ActionContent")
                    self.assertIsNotNone(content)
                    host = content.find("EnvironmentBuildable/BuildableReference")
                    self.assertEqual(host.get("BuildableName"), "Cat.app")
                    self.assertIn('"$SRCROOT/scripts/clean-extension-records.py" --built-app '
                                  '"$TARGET_BUILD_DIR/$FULL_PRODUCT_NAME"', content.get("scriptText"))


if __name__ == "__main__":
    unittest.main()
