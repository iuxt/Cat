#!/usr/bin/env python3
''':'
exec python3 "$0" "$@"
':'''
# The opening block also supports `bash scripts/build.py`.

import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile

import dmg


ROOT = Path(__file__).resolve().parent.parent
DEFAULT_BUILD_DIR = ROOT / ".build/release"
APP = "Cat"
EXTENSION = "FinderSyncExt"
ARCHITECTURES = {"arm64": ("arm64",), "x86_64": ("x86_64",), "universal": ("arm64", "x86_64")}
DERIVED_DATA = Path("DerivedData")
BUILT_APP = DERIVED_DATA / "Build/Products/Release" / f"{APP}.app"
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Support/lsregister"


def script(name, *args):
    return [sys.executable, str(ROOT / "scripts" / name), *args]


def current_version():
    return subprocess.check_output(script("version.py", "get"), cwd=ROOT, text=True).strip()


def package_names(version):
    stem = f"{APP}-v{version}"
    return f"{stem}.dmg", f"{stem}.app.zip"


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return f"{digest.hexdigest()}  {path.name}\n"


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def run_logged(log_path, *args):
    with log_path.open("w") as log, subprocess.Popen(
        args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, encoding="utf-8", errors="replace",
    ) as process:
        for line in process.stdout:
            log.write(line)
            print(line, end="", flush=True)
        status = process.wait()
        if status:
            raise subprocess.CalledProcessError(status, args)


def build_app(work_dir, log_path, version, arch="arm64"):
    derived_data = work_dir / DERIVED_DATA
    architectures = ARCHITECTURES[arch]
    run_logged(
        log_path, "/usr/bin/env", "-u", "GITLAB_TOKEN", "-u", "CAT_UPDATE_SIGNING_KEY",
        "-u", "SPARKLE_PRIVATE_KEY", "xcodebuild",
        "build", "-project", "Cat.xcodeproj", "-scheme", APP,
        "-configuration", "Release", "-derivedDataPath", derived_data,
        "-destination", "generic/platform=macOS", f"ARCHS={' '.join(architectures)}",
        "ONLY_ACTIVE_ARCH=NO", "MACOSX_DEPLOYMENT_TARGET=27.0",
        "CODE_SIGNING_ALLOWED=NO", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) RC_LOCAL_BUILD",
        "-clonedSourcePackagesDirPath", log_path.parent / "SourcePackages",
        f"MARKETING_VERSION={version}",
    )
    app = work_dir / BUILT_APP
    extension = app / f"Contents/PlugIns/{EXTENSION}.appex"
    for bundle, executable in ((app, APP), (extension, EXTENSION)):
        for architecture in architectures:
            run("lipo", "-verify_arch", architecture, bundle / "Contents/MacOS" / executable)
        with (bundle / "Contents/Info.plist").open("rb") as plist:
            info = plistlib.load(plist)
            if info.get("CFBundleShortVersionString") != version or info.get("CFBundleVersion") != version:
                raise ValueError(f"{bundle.name} does not have release version {version}.")
    run(*script("verify-archive-document-types.py", app))

    signing_dir = work_dir / "Signing"
    run(*script("local-entitlements.py", ROOT, signing_dir))
    for bundle in (app, extension):
        (bundle / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    # Re-seal the framework after Xcode removes the headers during embedding.
    run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", "-",
        app / "Contents/Frameworks/Sparkle.framework")
    for helper in ("7zz", "pigz", "cat-pgp"):
        run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", "-",
            "--entitlements", "Vendor/7zip/7zz.entitlements", app / "Contents/Helpers" / helper)
    for bundle, name in ((extension, EXTENSION), (app, APP)):
        run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", "-",
            "--entitlements", signing_dir / f"{name}.entitlements", bundle)
    run("codesign", "--verify", "--deep", "--strict", "--verbose=2", app)
    run(*script("verify-runtime-entitlements.py", app))
    return app


def unregister_build_app(app):
    # Xcode registers its build product even when it is only used for packaging.
    extension = app / f"Contents/PlugIns/{EXTENSION}.appex"
    for bundle, tool, option in (
        (extension, "/usr/bin/pluginkit", "-r"),
        (app, LSREGISTER, "-u"),
    ):
        if not bundle.is_dir():
            continue
        try:
            run(tool, option, bundle)
        except (OSError, subprocess.CalledProcessError) as error:
            print(f"Warning: Could not unregister {bundle}: {error}", file=sys.stderr)


def homebrew_create_dmg():
    # A different npm command also uses the name create-dmg.
    brew = shutil.which("brew")
    if brew:
        prefix = subprocess.run([brew, "--prefix", "create-dmg"], text=True, capture_output=True)
        if prefix.returncode == 0:
            tool = Path(prefix.stdout.strip()) / "bin/create-dmg"
            if tool.is_file() and os.access(tool, os.X_OK):
                return tool
    return None


def create_image(image, contents, log_path):
    background = contents / dmg.IMAGE
    background.parent.mkdir()
    shutil.copyfile(dmg.BACKGROUND, background)
    (contents / "Applications").symlink_to("/Applications", target_is_directory=True)
    volume = image.stem
    layout = dmg.render_layout(volume)
    tool = homebrew_create_dmg()
    if tool:
        # create-dmg removes .DS_Store from the source even with --skip-jenkins.
        # --add-file copies it after mounting, without asking Finder to arrange it.
        store = image.parent / "layout.DS_Store"
        store.write_bytes(layout)
        run_logged(log_path, tool, "--volname", volume, "--filesystem", "HFS+", "--format", "UDZO",
                   "--skip-jenkins", "--no-internet-enable", "--add-file", ".DS_Store", store,
                   "0", "0", image, contents)
    else:
        print("Homebrew create-dmg unavailable, using hdiutil with the same Finder layout.")
        (contents / ".DS_Store").write_bytes(layout)
        run_logged(log_path, "hdiutil", "create", "-volname", volume, "-fs", "HFS+",
                   "-srcfolder", contents, "-format", "UDZO", image)


def package_app(build_dir, app, version):
    packages = build_dir / "packages"
    packages.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=build_dir, prefix=".package-") as directory:
        staging = Path(directory)
        contents = staging / "dmg-contents"
        contents.mkdir()
        run("ditto", app, contents / app.name)
        image, archive = (staging / name for name in package_names(version))
        create_image(image, contents, build_dir / "package.log")
        dmg.verify_dmg(image, version)
        run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive)
        for artifact in (image, archive):
            artifact.with_name(artifact.name + ".sha256").write_text(checksum(artifact), encoding="ascii")
        for artifact in (image, archive):
            for path in (artifact, artifact.with_name(artifact.name + ".sha256")):
                os.replace(path, packages / path.name)
    print(f"Packages: {packages}")


def main():
    parser = argparse.ArgumentParser(description="Build and package the Cat macOS release.")
    parser.add_argument("--build-dir", type=Path, default=DEFAULT_BUILD_DIR, help="Build and package directory")
    parser.add_argument("--arch", choices=ARCHITECTURES, default="arm64", help="Release architecture (default: arm64)")
    parser.add_argument("--no-check", action="store_true", help="Skip the version consistency check")
    args = parser.parse_args()
    try:
        if not args.no_check:
            run(*script("version.py", "check"))
        version = current_version()
        build_dir = args.build_dir.resolve()
        build_dir.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="cat-release-") as directory:
            work_dir = Path(directory)
            try:
                app = build_app(work_dir, build_dir / "build.log", version, args.arch)
                package_app(build_dir, app, version)
            finally:
                unregister_build_app(work_dir / BUILT_APP)
    except subprocess.CalledProcessError as error:
        parser.exit(error.returncode, f"Build error: {error.cmd[0]} exited with status {error.returncode}.\n")
    except (OSError, ValueError, struct.error, plistlib.InvalidFileException) as error:
        parser.exit(1, f"Build error: {error}\n")


if __name__ == "__main__":
    main()
