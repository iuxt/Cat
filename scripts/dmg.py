"""Render and check the single-leaf Finder layout shipped with Cat."""

from io import BytesIO
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile


RESOURCES = Path(__file__).resolve().parent.parent / "Resources"
TEMPLATE = RESOURCES / "dmg.DS_Store"
BACKGROUND = RESOURCES / "dmg.svg"
IMAGE = Path(".background/install.svg")
POSITIONS = {"Applications": (495, 180), "Cat.app": (165, 180)}


def require(condition, message):
    if not condition:
        raise ValueError(f"Invalid DMG: {message}")


def background_alias(volume):
    """A v2 HFS+ file Alias, with no build-time file IDs, dates or mount paths."""
    name = volume.encode("ascii")
    require(0 < len(name) <= 27 and "/" not in volume and ":" not in volume, "invalid Alias volume name")
    folder, filename = IMAGE.parts

    def unicode_name(text):
        return struct.pack(">H", len(text)) + text.encode("utf-16be")

    # Alias extension lengths exclude the padding to a two-byte boundary.
    fields = [
        (0, folder.encode()),
        (16, bytes(8)), (17, bytes(8)),
        (2, f"{volume}:{folder}:\0{filename}".encode()),
        (14, unicode_name(filename)), (15, unicode_name(volume)),
        (18, f"/{IMAGE}".encode()), (19, f"/Volumes/{volume}".encode()),
        (-1, b""),
    ]
    tags = b"".join(struct.pack(">hH", key, len(value)) + value + bytes(len(value) % 2)
                    for key, value in fields)
    # The fixed 150-byte header uses Pascal names and unknown parent/file CNIDs.
    header = struct.Struct(">4xHHH28p4x2s2xI64pI12xhh16x")
    return header.pack(header.size + len(tags), 2, 0, name, b"H+", 0xFFFFFFFF,
                       filename.encode(), 0xFFFFFFFF, -1, -1) + tags


def leaf_offset(data):
    """Follow the template's Bud1 block directory to its single DSDB leaf."""
    # Block offsets are relative to byte 4. The low five bits encode log2(size).
    version, magic, directory, size, copy = struct.unpack_from(">I4sIII", data)
    require(version == 1 and magic == b"Bud1" and directory == copy, "Bud1 header")
    count, _, allocator, database, leaf = struct.unpack_from(">5I", data, directory + 4)
    require(count == 3 and (allocator & ~31) == directory and (1 << (allocator & 31)) == size
            and directory + size + 4 <= len(data), "block directory")
    # The block table is padded to 256 entries, followed by the DSDB index.
    toc = struct.unpack_from(">IB4sI", data, directory + 4 + 8 + 256 * 4)
    require(toc == (1, 4, b"DSDB", 1), "DSDB index")
    tree = struct.unpack_from(">5I", data, 4 + (database & ~31))
    start = 4 + (leaf & ~31)
    end = start + (1 << (leaf & 31))
    require(tree == (2, 0, 6, 1, 4096) and start + 4096 <= end <= len(data), "DSDB root")
    return start


def read_layout(data):
    """Check all six sorted records and locate the resizable part of the leaf."""
    start = leaf_offset(data)
    page = BytesIO(data[start:start + 4096])
    require(struct.unpack(">II", page.read(8)) == (0, 6), "DSDB leaf")

    def record(name, key, kind=b"blob"):
        prefix = struct.pack(">I", len(name)) + name.encode("utf-16be") + key + kind
        require(page.read(len(prefix)) == prefix, f"missing {name} {key!r}")
        length = struct.unpack(">I", page.read(4))[0] if kind == b"blob" else 4
        value = page.read(length)
        require(len(value) == length, f"truncated {key!r}")
        return value

    window = plistlib.loads(record(".", b"bwsp"))
    blob = record(".", b"icvp")
    options = plistlib.loads(blob)
    options_end = start + page.tell()
    length_offset = options_end - len(blob) - 4
    require(record(".", b"vSrn", b"long") == struct.pack(">I", 1), "view version")
    require(record(".", b"vstl", b"type") == b"icnv", "icon view")
    for name, position in POSITIONS.items():
        location = struct.unpack(">IIII", record(name, b"Iloc"))
        require(location[:2] == position, f"{name} position")
    require(isinstance(window, dict) and isinstance(options, dict), "view property lists")
    require(window.get("WindowBounds") == "{{240, 180}, {660, 400}}", "window bounds")
    for key in ("ShowToolbar", "ShowSidebar", "ContainerShowSidebar", "ShowStatusBar", "ShowPathbar", "ShowTabView"):
        require(window.get(key) is False, key)
    for key, value in {"iconSize": 128, "textSize": 16, "labelOnBottom": True,
                       "arrangeBy": "none", "backgroundType": 2, "showItemInfo": False,
                       "scrollPositionX": 0, "scrollPositionY": 0}.items():
        require(options.get(key) == value, key)
    return options, slice(length_offset, start + 4096), data[options_end:start + page.tell()]


def render_layout(volume):
    data = bytearray(TEMPLATE.read_bytes())
    options, span, following = read_layout(data)
    options["backgroundImageAlias"] = background_alias(volume)
    plist = plistlib.dumps(options, fmt=plistlib.FMT_BINARY)
    # Resize the icvp blob and move following records within the same page.
    tail = struct.pack(">I", len(plist)) + plist + following
    require(len(tail) <= span.stop - span.start, "layout exceeds leaf page")
    data[span] = tail.ljust(span.stop - span.start, b"\0")
    return bytes(data)


def verify_contents(root, volume, version):
    for path in (root / IMAGE, root / ".DS_Store"):
        require(path.is_file() and not path.is_symlink(), path.name)
    require(not (root / IMAGE.parent).is_symlink()
            and (root / IMAGE).read_bytes() == BACKGROUND.read_bytes(), "background SVG")
    link = root / "Applications"
    require(link.is_symlink() and os.readlink(link) == "/Applications", "Applications symlink")
    app = root / "Cat.app"
    executable = app / "Contents/MacOS/Cat"
    require(not app.is_symlink() and not executable.is_symlink()
            and executable.is_file() and os.access(executable, os.X_OK), "Cat.app")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    require(isinstance(info, dict) and info.get("CFBundleIdentifier") == "iuxt.cat"
            and info.get("CFBundleVersion") == version
            and info.get("CFBundleShortVersionString") == version, "Cat.app version or identifier")
    data = (root / ".DS_Store").read_bytes()
    options, _, _ = read_layout(data)
    require(options.get("backgroundImageAlias") == background_alias(volume), "background Alias")
    require(data == render_layout(volume), "unexpected changes to .DS_Store")


def verify_dmg(image, version):
    # A private mount point is safe even when a previous release is already open.
    with tempfile.TemporaryDirectory(prefix="cat-dmg-") as directory:
        root = Path(directory)
        subprocess.run(["hdiutil", "attach", "-quiet", "-readonly", "-nobrowse",
                        "-noautoopen", "-mountpoint", root, image], check=True)
        try:
            info = plistlib.loads(subprocess.check_output(["diskutil", "info", "-plist", root]))
            require(info.get("WritableVolume") is False, "volume is not read-only")
            require(info.get("VolumeName") == image.stem, "unexpected volume name")
            verify_contents(root, info["VolumeName"], version)
        finally:
            # A transient reader can keep the private, read-only volume busy.
            if subprocess.run(["hdiutil", "detach", "-quiet", root]).returncode:
                subprocess.run(["hdiutil", "detach", "-quiet", "-force", root], check=True)
    print(f"Verified {image.name}: read-only contents and Finder layout.")
