#!/usr/bin/env python3
"""Package the user-approved Swift bird icon cropped from the original concept."""
import base64
import hashlib
import pathlib
import subprocess
import sys
import tempfile

root=pathlib.Path(__file__).resolve().parent.parent
out=pathlib.Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=True)
data=base64.b64decode((root/'Sources/AppIcon-selected.jpg.b64').read_text().strip(),validate=True)
assert hashlib.sha256(data).hexdigest()=='97c129a0bb73a098329fedb4175540717dfed464c51d07424f58d407f2454b52', 'Selected icon integrity mismatch'
with tempfile.TemporaryDirectory() as directory:
    source=pathlib.Path(directory)/'selected.jpg'
    source.write_bytes(data)
    subprocess.run(['sips','-s','format','png','-z','1024','1024',str(source),'--out',str(out/'AppIcon1024.png')],check=True)
print('Packaged selected Swift bird icon from the approved render')
