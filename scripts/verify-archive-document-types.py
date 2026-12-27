#!/usr/bin/env python3
"""Reject app builds that cannot receive associated archive documents."""
import pathlib
import plistlib
import sys

app = pathlib.Path(sys.argv[1])
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
expected = {
    "public.zip-archive", "org.7-zip.7-zip-archive", "com.rarlab.rar-archive",
    "public.tar-archive", "org.gnu.gnu-zip-tar-archive",
}
declared = {
    type_id
    for document in info.get("CFBundleDocumentTypes", [])
    if document.get("CFBundleTypeRole") == "Viewer"
    for type_id in document.get("LSItemContentTypes", [])
}
missing = expected - declared
if missing:
    sys.exit("Archive document declarations missing; installation cancelled: " + ", ".join(sorted(missing)))

imported = {
    declaration.get("UTTypeIdentifier")
    for declaration in info.get("UTImportedTypeDeclarations", [])
    if declaration.get("UTTypeTagSpecification", {}).get("public.filename-extension")
    and {"public.data", "public.archive"}.issubset(declaration.get("UTTypeConformsTo", []))
}
missing = (expected - {"public.zip-archive"}) - imported
if missing:
    sys.exit("Missing archive extensions or file type conformance for " + ", ".join(sorted(missing)))
print("PASS: archive document types, file type conformances and filename extensions included in app bundle")
