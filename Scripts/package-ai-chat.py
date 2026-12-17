#!/usr/bin/env python3
"""Bundle the exact reviewed web resources; do not download or execute an IPA."""
import hashlib
import io
import pathlib
import shutil
import stat
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "Sources" / "AIChatAssets.zip"
EXPECTED = "be6d59fe2b156187853a2a94fa447fb6755c5cbf397f8f8cc9de9c72d7aa9d8a"

def main():
    if not ARCHIVE.is_file():
        raise SystemExit("Missing required original AI Chat resources")
    raw = ARCHIVE.read_bytes()
    if hashlib.sha256(raw).hexdigest() != EXPECTED:
        raise SystemExit("AI Chat asset archive SHA-256 mismatch")
    dest = pathlib.Path(sys.argv[1]) / "AIChat"
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        entries = archive.infolist()
        if len(entries) != 38 or sum(e.file_size for e in entries) > 4 * 1024 * 1024:
            raise SystemExit("Unexpected AI Chat assets")
        if archive.testzip() is not None:
            raise SystemExit("Corrupt AI Chat archive")
        files = {}
        for entry in entries:
            path = pathlib.PurePosixPath(entry.filename)
            kind = stat.S_IFMT(entry.external_attr >> 16)
            if (path.is_absolute() or ".." in path.parts or "\\" in entry.filename
                    or entry.is_dir() or kind not in (0, stat.S_IFREG)
                    or entry.filename in files):
                raise SystemExit("Unsafe or duplicate chat asset")
            if path.suffix not in (".html", ".css", ".js", ".woff2") and path.name != "LICENSE":
                raise SystemExit("Unexpected resource type")
            files[entry.filename] = archive.read(entry)
        required = ("index.html", "mobile-api.js", "src/renderer/chat.js",
                    "src/renderer/app.js", "src/renderer/markdown.js",
                    "src/vendor/katex/katex.min.js")
        if any(not files.get(name) for name in required):
            raise SystemExit("Missing essential chat resource")
        if sum(name.endswith(".woff2") for name in files) != 20:
            raise SystemExit("Incomplete original fonts")
        if b"const BASE = 'https://tokenfast.click/v1';" not in files["mobile-api.js"] or b"canStream = false" not in files["mobile-api.js"]:
            raise SystemExit("Native API adapter missing")
        # Permit local data/blob downloads for image export, not direct API calls.
        html = files["index.html"]
        if html.count(b"connect-src 'none'") != 1:
            raise SystemExit("Unexpected web content policy")
        files["index.html"] = html.replace(b"connect-src 'none'", b"connect-src data: blob:")
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir()
    for name, data in files.items():
        out = dest.joinpath(*pathlib.PurePosixPath(name).parts)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(data)
    print("PASS: all 38 original AI Chat web assets bundled, including 20 fonts")

if __name__ == "__main__":
    main()
