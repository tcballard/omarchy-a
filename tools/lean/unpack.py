"""Read the earlier CI run's audited ARM64 filesystem into a disposable sparse file."""
import hashlib
import json
from pathlib import Path
import subprocess
import tomllib

image = Path("image")
manifest = tomllib.loads((image / 'release.toml').read_text())
root = manifest['root']
for record in (root, root['map']):
    with (image / record['file']).open('rb') as inp:
        assert hashlib.file_digest(inp, 'sha256').hexdigest() == record['sha256']
layout = json.loads((image / 'root.map.json').read_text())
assert layout['format'] == 1 and layout['block_size'] == 4096
assert 0 < layout['blocks'] < 5_000_000
with open('test.ext4', 'xb') as out, subprocess.Popen(
        ['zstd', '-dc', 'image/root.blocks.zst'], stdout=subprocess.PIPE) as reader:
    out.truncate(layout['blocks'] * 4096)
    for start, count in layout['ranges']:
        assert 0 <= start < start+count <= layout['blocks']
        out.seek(start*4096)
        left = count*4096
        while left:
            data = reader.stdout.read(min(left, 1024*1024))
            if not data:
                raise RuntimeError('Short image')
            out.write(data)
            left -= len(data)
    assert not reader.stdout.read(1)
    assert reader.wait(timeout=10) == 0
