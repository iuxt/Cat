#!/usr/bin/env python3
"""Exercise release history against isolated Git repositories."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from deploy import INSTALL_NOTES, release_body
from release_history import release_changelog, release_history


class ReleaseHistoryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.git("init", "-q", "-b", "main")

    def git(self, *args, **env):
        subprocess.run([
            "git", "-c", "user.name=Cat", "-c", "user.email=cat@example.org",
            "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false",
            "-c", "core.hooksPath=/dev/null", *args,
        ], check=True, cwd=self.root, env={**os.environ, **env}, stdout=subprocess.DEVNULL)

    def commit(self, title, second=0):
        self.git("commit", "--allow-empty", "-m", title,
                 GIT_COMMITTER_DATE=f"2026-01-01T00:00:{second:02d}Z")

    def commit_version(self, version):
        (self.root / "VERSION").write_text(version + "\n")
        self.git("add", "VERSION")
        self.commit(version)
        return subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=self.root, text=True).strip()

    def release_plan(self, before):
        # Run the CLI with real version validation and isolated local Git refs.
        source = Path(__file__).resolve().parent.parent
        for file in ("scripts/deploy.py", "scripts/build.py", "scripts/dmg.py", "scripts/release_history.py",
                     "scripts/version.py", "Cat.xcodeproj/project.pbxproj", "Cat/Info.plist", "FinderSyncExt/Info.plist"):
            target = self.root / file
            target.parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(source / file, target)
        subprocess.run([sys.executable, "scripts/version.py", "sync"], cwd=self.root, check=True,
                       stdout=subprocess.DEVNULL)
        result = subprocess.run([sys.executable, "scripts/deploy.py", "plan", "--before", before],
                                cwd=self.root, text=True, capture_output=True, check=True)
        return result.stdout.splitlines()

    def test_plan_allows_first_release_numeric_upgrade_and_retry(self):
        before = self.commit_version("1.9.9")
        self.assertEqual(self.release_plan("0" * 40), ["publish=true", "tag=v1.9.9"])
        self.git("tag", "v1.9.9")
        self.commit_version("1.10.0")
        self.git("tag", "v2.0.0-rc.1")
        expected = ["publish=true", "tag=v1.10.0"]
        self.assertEqual(self.release_plan(before), expected)
        self.git("tag", "-a", "v1.10.0", "-m", "Stable")
        self.assertEqual(self.release_plan(before), expected)
        self.commit("Different commit")
        self.assertEqual(self.release_plan(before), ["publish=false"])

    def test_plan_blocks_untagged_downgrade_and_rebound_below_release(self):
        before = self.commit_version("3.2.3")
        self.assertEqual(self.release_plan(before), ["publish=false"])
        rollback = self.commit_version("3.1.9")
        self.assertEqual(self.release_plan(before), ["publish=false"])
        self.git("tag", "v3.2.3", before)
        self.commit_version("3.1.10")
        self.assertEqual(self.release_plan(rollback), ["publish=false"])
        self.assertEqual(self.release_plan("0" * 40), ["publish=false"])

    def test_previous_release_and_retry(self):
        self.commit("Old change")
        self.git("tag", "v1.9.0")
        self.commit("Published change")
        self.git("tag", "-a", "v1.10.0", "-m", "Stable")
        self.git("checkout", "-qb", "unmerged")
        self.commit("Unrelated change")
        self.git("tag", "v1.11.0")
        self.git("checkout", "-q", "main")
        self.commit("New change")
        self.git("tag", "v2.0.0-rc.1")
        self.git("tag", "v1.12.0-experimental")
        self.git("tag", "v1.65535.0")
        self.commit("Release version 2.0.0")
        expected = ("v1.10.0", ["New change"])
        self.assertEqual(release_history(self.root, "v2.0.0"), expected)
        self.git("tag", "v2.0.0")
        self.assertEqual(release_history(self.root, "v2.0.0"), expected)

    def test_first_release_keeps_duplicate_and_descriptive_titles(self):
        title = "更新版本至1.0.0，添加 [Finder] *support* & `tools`"
        self.commit(title, 4)
        self.git("tag", "v1.0.0-beta.1")
        self.commit("Bump version to 1.0.0 and fix export", 3)
        self.commit(title, 1)
        self.commit("Newer", 2)
        for subject in ("1.0.0", "v1.0.0", "v1.0.0-beta.1", "Bump version to 1.0.0",
                        "chore(release): v1.0.0", "更新版本至1.0.0"):
            self.commit(subject)
        self.assertEqual(release_history(self.root, "v1.0.0"),
                         (None, [title, "Bump version to 1.0.0 and fix export", "Newer", title]))

    def test_includes_merged_changes_but_not_the_merge(self):
        self.commit("Initial")
        self.git("tag", "v1.0.0")
        self.git("checkout", "-qb", "feature")
        self.commit("Feature")
        self.git("checkout", "-q", "main")
        self.git("merge", "--no-ff", "-m", "Merge feature", "feature")
        self.assertEqual(release_history(self.root, "v1.0.1"), ("v1.0.0", ["Feature"]))

    def test_only_version_commit_on_first_release_retry(self):
        self.commit("v1.0.0")
        self.git("tag", "v1.0.0")
        self.assertEqual(release_history(self.root, "v1.0.0"), (None, []))
        self.assertEqual(release_changelog(self.root, "v1.0.0"),
                         "## Changelog\n\n[Full commit history](https://github.com/iuxt/Cat/commits/v1.0.0)")

    def test_markdown_includes_only_current_manual_section_and_installation(self):
        self.commit("Initial")
        self.git("tag", "v1.0.0")
        self.commit("修复 Finder")
        (self.root / "CHANGELOG.md").write_text(
            "# Changelog\n\n## [Unreleased]\nComing soon\n\n## [1.0.10]\nOther\n"
            "## [1.0.1] - 2026-12-27\n\n### Highlights\n\nA **manual** note.\n\n## [1.0.0]\nOld\n",
            encoding="utf-8",
        )
        changelog = release_changelog(self.root, "v1.0.1")
        self.assertEqual(changelog, "### Highlights\n\nA **manual** note.\n\n## Changelog\n\n- 修复 Finder\n\n"
                                    "[Full commit history](https://github.com/iuxt/Cat/compare/v1.0.0...v1.0.1)")
        self.assertEqual(release_body(changelog), changelog + "\n\n## Installation\n\n" + INSTALL_NOTES)

    def test_markdown_treats_subjects_as_literal_text(self):
        self.commit("更新 [Finder] *support* & `tools`")
        self.commit("1. <details> \\ path ]]>")
        self.commit("## Details")
        self.commit("---")
        changelog = release_changelog(self.root, "v1.0.0")
        self.assertIn(r"- 更新 \[Finder\] \*support\* \& \`tools\`", changelog)
        self.assertIn(r"- 1\. \<details\> \\ path \]\]\>", changelog)
        self.assertIn(r"- \## Details", changelog)
        self.assertIn(r"- \---", changelog)

    def test_limit_after_filtering(self):
        for index in range(101):
            self.commit(f"Change {index}")
        self.commit("v1.0.0")
        self.assertEqual(release_history(self.root, "v1.0.0"),
                         (None, [f"Change {index}" for index in range(100, 0, -1)]))


if __name__ == "__main__":
    unittest.main()
