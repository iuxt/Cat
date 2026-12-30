#!/usr/bin/env python3
"""Prepare a GitHub Release from VERSION and verify its packaged assets."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from zipfile import BadZipFile, ZipFile

from build import DEFAULT_BUILD_DIR, ROOT, checksum, current_version, package_names, script
from release_history import REPOSITORY, release_changelog, stable_tags
from version import version_parts


INSTALL_NOTES = """Apple Silicon (arm64), macOS 27 or later.

This build is signed with an Apple Development certificate and is not notarized by Apple.
Download the DMG and drag Cat to Applications. If macOS blocks the
first launch, follow [Apple's instructions](https://support.apple.com/en-gb/102445)
to allow it in System Settings → Privacy & Security → Open Anyway.
Then enable Cat's Finder extension in System Settings.

The Apple Development and Developer ID builds share the same configuration database at `~/Library/Application Support/Cat/CatDatabase.sqlite` as of Cat 4.0.2.
"""


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def plan(before):
    if not re.fullmatch(r"[0-9a-f]{40}", before):
        raise ValueError("--before must be the push event's previous commit SHA.")
    subprocess.run(script("version.py", "check"), cwd=ROOT, check=True)
    version = current_version()
    current = version_parts(version, "VERSION")
    tag = f"v{version}"
    if before != "0" * 40 and git("ls-tree", "--name-only", before, "--", "VERSION"):
        previous = git("show", f"{before}:VERSION")
        if current <= version_parts(previous, "previous VERSION"):
            print(f"VERSION did not increase ({previous} to {version}).", file=sys.stderr)
            print("publish=false")
            return

    # An earlier push may itself have rolled back VERSION. Never publish
    # below an existing stable release, even on a branch's first push.
    latest = next(stable_tags(ROOT), None)
    if latest and current < latest[1]:
        print(f"{tag} is older than {latest[0]}.", file=sys.stderr)
        print("publish=false")
        return

    if git("tag", "--list", tag) and git("rev-parse", f"refs/tags/{tag}^{{commit}}") != git("rev-parse", "HEAD"):
        print(f"Tag {tag} already records a different commit. Use a new version for another release.", file=sys.stderr)
        print("publish=false")
        return

    print(f"publish=true\ntag={tag}")


RELEASES = f"{REPOSITORY}/releases"
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def release_body(changelog):
    return f"{changelog}\n\n## Installation\n\n{INSTALL_NOTES}"


def generate_appcast(package, version, tools, private_key, changelog):
    with ZipFile(package) as archive:
        info = plistlib.loads(archive.read("Cat.app/Contents/Info.plist"))
    source = plistlib.loads((ROOT / "Cat/Info.plist").read_bytes())
    if (info.get("CFBundleIdentifier") != "iuxt.cat"
            or info.get("CFBundleVersion") != version
            or info.get("CFBundleShortVersionString") != version
            or info.get("SUFeedURL") != f"{RELEASES}/latest/download/appcast.xml"
            or info.get("SUPublicEDKey") != source["SUPublicEDKey"]
            or not info.get("SURequireSignedFeed")):
        raise ValueError("Unexpected application, version or Sparkle configuration in ZIP.")

    # Isolate this ZIP from the DMG, previous appcasts and other releases.
    prefix = f"{RELEASES}/download/v{version}/"
    release_url = f"{RELEASES}/tag/v{version}"
    with tempfile.TemporaryDirectory(dir=package.parent, prefix=".appcast-") as directory:
        staging = Path(directory)
        shutil.copyfile(package, staging / package.name)
        # Embed the notes before signing. No separate Markdown asset is published.
        markdown = changelog.replace("]]>", "]]&gt;")
        (staging / package.with_suffix(".md").name).write_text(markdown, encoding="utf-8")
        feed = staging / "appcast.xml"
        subprocess.run([
            tools / "generate_appcast", "--ed-key-file", "-", "--download-url-prefix", prefix,
            "--link", release_url, "--full-release-notes-url", release_url, "--embed-release-notes", staging,
        ], input=private_key, stdout=sys.stderr, check=True)

        channel = ET.parse(feed).find("channel")
        item = channel.find("item") if channel is not None else None
        enclosure = item.find("enclosure") if item is not None else None
        if (enclosure is None or len(channel.findall("item")) != 1
                or channel.findtext(SPARKLE + "bundleIdentifier") != info["CFBundleIdentifier"]
                or item.findtext(SPARKLE + "version") != version
                or item.findtext("description") != markdown
                or item.find("description").get(SPARKLE + "format") != "markdown"
                or enclosure.get("url") != prefix + package.name
                or enclosure.get("length") != str(package.stat().st_size)
                or not enclosure.get(SPARKLE + "edSignature")):
            raise ValueError("Invalid Sparkle appcast. Check the release ZIP and signing key.")

        verify = [tools / "sign_update", "--ed-key-file", "-", "--verify"]
        subprocess.run([*verify, feed], input=private_key, stdout=sys.stderr, check=True)
        subprocess.run([*verify, package, enclosure.get(SPARKLE + "edSignature")],
                       input=private_key, stdout=sys.stderr, check=True)
        return feed.replace(package.with_name("appcast.xml"))


def assets(build_dir, key_file):
    # Pass the private key only via stdin to the Sparkle signing tools.
    secret = os.environ.pop("SPARKLE_PRIVATE_KEY", "")
    private_key = (key_file.read_bytes() if key_file else secret.encode("ascii")).strip()
    if not private_key:
        raise ValueError("Provide --ed-key-file or set the SPARKLE_PRIVATE_KEY Actions secret.")
    version = current_version()
    changelog = release_changelog(ROOT, f"v{version}")
    tools = build_dir / "SourcePackages/artifacts/sparkle/Sparkle/bin"
    files = []
    for name in package_names(version):
        package = build_dir / "packages" / name
        digest = package.with_name(name + ".sha256")
        if digest.read_text(encoding="ascii") != checksum(package):
            raise ValueError(f"SHA-256 mismatch for {package}.")
        files.extend((package, digest))
        if name.endswith(".app.zip"):
            files.append(generate_appcast(package, version, tools, private_key, changelog))
    notes = build_dir / "release-notes.md"
    notes.write_text(release_body(changelog), encoding="utf-8")
    print(f"notes={notes}\nfiles<<EOF")
    for file in files:
        print(file)
    print("EOF")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    planner = commands.add_parser("plan", help="Determine whether a push needs a release")
    planner.add_argument("--before", required=True, help="Commit before the push")
    commands.add_parser("notes", help="Preview the GitHub Release body without building or signing")
    verifier = commands.add_parser("assets", help="Verify packages and emit outputs for GitHub Actions")
    verifier.add_argument("--build-dir", type=Path, default=DEFAULT_BUILD_DIR)
    verifier.add_argument("--ed-key-file", type=Path, help="Sparkle private key file for local signing")
    args = parser.parse_args()
    try:
        if args.command == "plan":
            plan(args.before)
        elif args.command == "notes":
            print(release_body(release_changelog(ROOT, f"v{current_version()}")), end="")
        else:
            assets(args.build_dir.resolve(), args.ed_key_file)
    except subprocess.CalledProcessError as error:
        parser.exit(error.returncode, f"Release error: {error.cmd[0]} exited with status {error.returncode}.\n")
    except (OSError, ValueError, KeyError, BadZipFile, ET.ParseError, plistlib.InvalidFileException) as error:
        parser.exit(1, f"Release error: {error}\n")


if __name__ == "__main__":
    main()
