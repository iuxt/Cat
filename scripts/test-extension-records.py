#!/usr/bin/env python3
"""Check scheme and installer cleanup with simulated extension registrations."""

from io import StringIO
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


def record(path, identifier="iuxt.cat"):
    return f"{'-' * 80}\npath:   {path} (0x7698)\nidentifier:   {identifier}\n"


class ExtensionRecordTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="Cat build ")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.products = self.root / "Build/Products"
        self.app = self.products / "Debug/Cat.app"
        self.installed = self.root / "Applications/Cat.app"
        self.backup = self.installed.parent / ".Cat-install.uXiFhG/previous.app"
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

    def run_cleanup(self, *args):
        with patch("sys.argv", ["cleanup", *map(str, args)]), patch("sys.stdout", new_callable=StringIO) as out:
            cleanup["main"]()
            return out.getvalue()

    def test_removes_duplicate_host_records_without_counting_embedded_extension_twice(self):
        current = record(self.installed) + record(self.installed / EXTENSION, "iuxt.cat.FinderSyncExt")
        stale = record(self.backup) * 2 + record(self.backup / EXTENSION, "iuxt.cat.FinderSyncExt")
        self.query.side_effect = [current + stale, current]
        self.run_cleanup("--keep-installed", self.installed)
        self.assertEqual(self.run_tool.call_args_list, [call([cleanup["LSREGISTER"], "-u", self.backup])] * 2)
        self.assertEqual(self.query.call_count, 2)

    def test_install_backup_dry_run_reports_missing_cat_paths_once(self):
        other = self.installed.parent / ".Cat-install.6ZOnwa/previous.app"
        self.query.return_value = (
            record(self.backup) * 2 + record(other / EXTENSION, "iuxt.cat.FinderSyncExt")
        )
        out = self.run_cleanup("--keep-installed", self.installed, "--dry-run")
        self.assertEqual(out.splitlines(), [f"Would unregister {path}" for path in sorted([other, self.backup])])
        self.run_tool.assert_not_called()
        self.assertEqual(self.query.call_count, 1)

    def test_skips_live_backups_symlinks_other_ids_and_unrelated_locations(self):
        folder = self.installed.parent
        self.backup.mkdir(parents=True)
        link = folder / ".Cat-install.a12345/previous.app"
        link.parent.mkdir()
        link.symlink_to(self.root / "does-not-exist")
        stage = folder / ".Cat-install.b12345"
        stage.symlink_to(self.root)
        foreign = folder / ".Cat-install.c12345/previous.app"
        self.query.return_value = "".join(record(path) for path in [
            self.installed, self.backup, link, stage / "previous.app",
            self.root / ".Cat-install.a12345/previous.app",
            folder / ".Cat-install.short/previous.app", folder / ".Cat-install.toolong/previous.app",
            folder / ".Cat-install.abc-12/previous.app", folder / ".Cat-install.a12345/Cat.app",
            folder / "old.app",
        ]) + record(foreign, "other.app") + record(foreign / EXTENSION, "iuxt.cat.FinderSyncExt")
        self.query.return_value += record(folder / ".Cat-install.d12345/previous.app", "cn.wflixu.rclick")
        self.run_cleanup("--keep-installed", self.installed)
        self.run_tool.assert_not_called()
        self.assertEqual(self.query.call_count, 1)

    def test_rechecks_missing_backup_before_retry(self):
        self.query.return_value = record(self.backup) * 2
        self.run_tool.side_effect = lambda *args: self.backup.mkdir(parents=True)
        self.run_cleanup("--keep-installed", self.installed)
        self.run_tool.assert_called_once_with([cleanup["LSREGISTER"], "-u", self.backup])

    def test_limits_retries_and_reports_remaining_records(self):
        self.query.return_value = record(self.backup) * 10
        with patch("sys.stderr", new_callable=StringIO) as err, self.assertRaises(SystemExit) as failure:
            self.run_cleanup("--keep-installed", self.installed)
        self.assertEqual(failure.exception.code, 1)
        self.assertIn(str(self.backup), err.getvalue())
        self.assertEqual(self.run_tool.call_count, 3)
        self.assertEqual(self.query.call_count, 2)

    def test_default_missing_cleanup_and_project_build_selection_are_preserved(self):
        missing = self.root / "old.app"
        (self.root / "info.plist").write_bytes(plistlib.dumps({"WorkspacePath": str(ROOT / "Cat.xcodeproj")}))
        self.query.return_value = record(self.installed) + record(self.app) + record(missing, "cn.wflixu.rclick")
        self.assertEqual(self.run_cleanup("--dry-run"), f"Would unregister {missing}\n")
        self.assertEqual(self.run_cleanup("--dry-run", "--keep-installed", self.installed),
                         f"Would unregister {self.app}\n")
        self.run_tool.assert_not_called()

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

    def test_host_cleanup_refreshes_only_a_displaced_elected_extension(self):
        executable = self.installed / "Contents/MacOS/Cat"
        extension = self.installed / EXTENSION
        entry = f"+    iuxt.cat.FinderSyncExt(3.2.8)\tuuid\tdate\t{extension}\n"
        with patch.dict(cleanup["refresh_displaced_extension"].__globals__, INSTALLATIONS=(self.installed,)):
            self.query.side_effect = [entry + f"+\t{self.app / EXTENSION}\n", f"{executable}\n"]
            cleanup["unregister_build_app"](self.app, False)
        self.assertEqual(self.run_tool.call_args_list, [
            call([cleanup["LSREGISTER"], "-u", self.app], capture_output=True),
            call(["/usr/bin/pluginkit", "-r", self.app / EXTENSION], check=True),
            call(["/usr/bin/pluginkit", "-a", extension], check=True),
        ])

    def test_local_installer_owns_the_final_registration(self):
        product = self.root / ".local-build.123456/DerivedData/Build/Products/Release/Cat.app"
        product.parent.mkdir(parents=True)
        self.app.rename(product)
        with patch.dict(cleanup["unregister_build_app"].__globals__, INSTALLATIONS=(self.installed,)):
            cleanup["unregister_build_app"](product, False)
        self.run_tool.assert_called_once_with([cleanup["LSREGISTER"], "-u", product], capture_output=True)
        self.assertEqual(self.query.call_count, 1)

    def test_refresh_skips_disabled_offline_running_and_ambiguous_installations(self):
        refresh = cleanup["refresh_displaced_extension"]
        other = self.root / "User/Applications/Cat.app"
        host = f"{self.installed}/Contents/MacOS/Cat\n"
        running = host + f"{self.installed / EXTENSION}/Contents/MacOS/FinderSyncExt\n"
        with patch.dict(refresh.__globals__, INSTALLATIONS=(self.installed, other)):
            self.query.return_value = host
            for election in ("-", " ", "?", "!"):
                refresh(f"{election}\t{self.installed / EXTENSION}\n")
            refresh(f"+\t{self.installed / EXTENSION}\n+\t{other / EXTENSION}\n")
            self.query.assert_not_called()
            for processes in ("", running, f"{self.app}/Contents/MacOS/Cat\n"):
                self.query.return_value = processes
                refresh(f"+\t{self.installed / EXTENSION}\n")
        self.run_tool.assert_not_called()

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
