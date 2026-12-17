#!/usr/bin/env python3
"""Package the reviewed original web UI, not its executable or signing files."""
import hashlib
import io
import json
import pathlib
import shutil
import sys
import tarfile
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "Sources" / "AIChatAssets.zip"
EXPECTED = "780910f52a69753b8b25a402188869c3b784dc01c37f271bdc06aac6cffd463a"
FONT_PREFIX = "src/vendor/katex/fonts/"
FONT_PACKAGE = "https://registry.npmjs.org/katex/-/katex-0.16.11.tgz"

def digest(data):
    return hashlib.sha256(data).hexdigest()

def main():
    if not ARCHIVE.is_file():
        print("::warning::AIChatAssets.zip is not in Sources; original chat assets are not bundled in this build.")
        return
    raw = ARCHIVE.read_bytes()
    if digest(raw) != EXPECTED:
        raise SystemExit("AI Chat assets archive SHA-256 mismatch")
    dest = pathlib.Path(sys.argv[1]) / "AIChat"
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir()
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        if len(z.infolist()) > 100 or sum(i.file_size for i in z.infolist()) > 4 * 1024 * 1024:
            raise SystemExit("Unexpected AI Chat asset size")
        for info in z.infolist():
            path = pathlib.PurePosixPath(info.filename)
            if path.is_absolute() or ".." in path.parts or "\\" in info.filename:
                raise SystemExit("Unsafe asset name")
            if info.is_dir() or info.filename == "katex-fonts.json":
                continue
            out = dest.joinpath(*path.parts)
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(z.read(info))
        fonts = json.loads(z.read("katex-fonts.json"))
    # Restore exact upstream font bytes from the pinned KaTeX package.
    # Each font is checked against its digest in the provided original IPA.
    with urllib.request.urlopen(FONT_PACKAGE, timeout=60) as response:
        tgz = response.read(16 * 1024 * 1024 + 1)
    if len(tgz) > 16 * 1024 * 1024:
        raise SystemExit("KaTeX archive exceeds size limit")
    with tarfile.open(fileobj=io.BytesIO(tgz), mode="r:gz") as tar:
        for name, expected in fonts.items():
            if not name.startswith(FONT_PREFIX) or pathlib.PurePosixPath(name).name != name[len(FONT_PREFIX):] or not name.endswith(".woff2"):
                raise SystemExit("Unexpected font path")
            member = tar.getmember("package/dist/fonts/" + pathlib.PurePosixPath(name).name)
            if not member.isfile() or member.size > 1024 * 1024:
                raise SystemExit("Invalid font member")
            data = tar.extractfile(member).read()
            if digest(data) != expected:
                raise SystemExit("Original KaTeX font digest mismatch: " + name)
            out = dest / name
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(data)
    for name in ("index.html", "mobile-api.js", "src/renderer/chat.js", "src/renderer/app.js"):
        if not (dest / name).is_file():
            raise SystemExit("Missing chat asset: " + name)
    print("PASS: original AI Chat web assets embedded in app bundle")

if __name__ == "__main__":
    main()
