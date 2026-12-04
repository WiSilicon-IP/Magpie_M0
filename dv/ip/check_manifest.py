#!/usr/bin/env python3
"""Verify vendored files against recorded source and copy SHA-256 hashes."""
import hashlib
import json
from pathlib import Path
root = Path(__file__).resolve().parents[2]
manifest = json.loads(Path(__file__).with_name('MANIFEST.m1a.json').read_text())
failures = []
for entry in manifest['files']:
    path = root / entry['copy_path']
    actual = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    # copy_sha256 是目前內容；有 local_change（例如授權標頭）時與上游 source_sha256 不同是預期的
    expect_source = 'local_change' not in entry
    if actual != entry['copy_sha256'] or (expect_source and actual != entry['source_sha256']):
        failures.append(entry['source_path'])
print(f"{'FAIL' if failures else 'PASS'}: {len(manifest['files'])} files; first failure: {failures[0] if failures else 'none'}")
raise SystemExit(bool(failures))
