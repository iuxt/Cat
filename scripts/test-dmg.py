#!/usr/bin/env python3
"""Check Finder metadata and package disposable images without opening Finder."""

from pathlib import Path
import plistlib
import shutil
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

import build
import dmg


class LayoutTests(unittest.TestCase):
    def test_background(self):
        svg = ET.parse(dmg.BACKGROUND).getroot()
        self.assertEqual(svg.get("viewBox"), "0 0 660 400")
        self.assertEqual(svg.find("{*}rect").get("fill"), "#F1F1F5")
        self.assertEqual(svg.find("{*}path").get("fill"), "#4E5969")

    def test_volume_changes_preserve_records_and_update_alias(self):
        template = dmg.TEMPLATE.read_bytes()
        for version in ("2.3.9", "2.3.10", "65534.65534.65534"):
            with self.subTest(version=version):
                volume = Path(build.package_names(version)[0]).stem
                data = dmg.render_layout(volume)
                self.assertEqual(len(data), len(template))
                self.assertEqual(data, dmg.render_layout(volume))
                options, _, _ = dmg.read_layout(data)
                alias = options["backgroundImageAlias"]
                # Decode the actual Alias fields independently of the writer.
                self.assertEqual(struct.unpack_from(">HHH28p", alias, 4),
                                 (len(alias), 2, 0, volume.encode()))
                self.assertEqual(struct.unpack_from(">64p", alias, 50)[0], b"install.svg")
                pos, tags = 150, {}
                while pos < len(alias):
                    tag, length = struct.unpack_from(">hH", alias, pos)
                    tags[tag] = alias[pos + 4:pos + 4 + length]
                    pos += 4 + length + length % 2
                self.assertEqual((pos, tag, length), (len(alias), -1, 0))
                self.assertEqual(tags[2], volume.encode() + b":.background:\0install.svg")
                self.assertEqual(tags[15], struct.pack(">H", len(volume)) + volume.encode("utf-16be"))
                self.assertEqual(tags[18], b"/.background/install.svg")
                self.assertEqual(tags[19], b"/Volumes/" + volume.encode())
                self.assertNotIn(20, tags)  # No Alias pointing back to a local DMG.
        self.assertEqual(dmg.TEMPLATE.read_bytes(), template)

    def test_rejects_damaged_layout(self):
        data = dmg.render_layout("Cat-v2.3.9")
        for old, new in ((b"Bud1", b"Bud2"), (b"DSDB", b"DSDX"), (b"icnv", b"clmv"),
                         (b"660, 400", b"650, 400"), (b"none", b"name"),
                         (struct.pack(">d", 128), struct.pack(">d", 64)),
                         (struct.pack(">d", 16), struct.pack(">d", 12)),
                         (struct.pack(">II", 165, 180), struct.pack(">II", 166, 180)),
                         (struct.pack(">II", 495, 180), struct.pack(">II", 495, 181))):
            with self.subTest(value=old), self.assertRaises(ValueError):
                dmg.read_layout(data.replace(old, new, 1))


@unittest.skipUnless(sys.platform == "darwin", "requires macOS disk images")
class PackageTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="Cat DMG test ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.app = self.root / "Cat.app"
        executable = self.app / "Contents/MacOS/Cat"
        executable.parent.mkdir(parents=True)
        executable.write_text("#!/bin/sh\nexit 0\n")
        executable.chmod(0o755)
        (self.root / "scripts").mkdir()
        shutil.copyfile(build.ROOT / "scripts/version.py", self.root / "scripts/version.py")

    def package(self, version):
        (self.root / "VERSION").write_text(version + "\n")
        with patch.object(build, "ROOT", self.root):
            current = build.current_version()
        info = {"CFBundleIdentifier": "iuxt.cat", "CFBundleVersion": version,
                "CFBundleShortVersionString": version}
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        build.package_app(self.root, self.app, current)
        for name in build.package_names(version):
            package = self.root / "packages" / name
            self.assertEqual(package.with_name(name + ".sha256").read_text(), build.checksum(package))

    def test_version_change_and_fallback(self):
        self.package("2.3.9")
        with patch.object(build, "homebrew_create_dmg", return_value=None):
            self.package("2.3.10")

    def test_stale_alias_stops_publication(self):
        stale = dmg.render_layout("Cat-v2.3.9")
        with patch.object(build, "homebrew_create_dmg", return_value=None), \
                patch.object(dmg, "render_layout", return_value=stale), \
                self.assertRaisesRegex(ValueError, "background Alias"):
            self.package("2.3.10")
        self.assertEqual(list((self.root / "packages").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
