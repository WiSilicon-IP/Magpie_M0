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
    if actual != entry['source_sha256'] or actual != entry['copy_sha256']:
        failures.append(entry['source_path'])
print(f"{'FAIL' if failures else 'PASS'}: {len(manifest['files'])} files; first failure: {failures[0] if failures else 'none'}")
raise SystemExit(bool(failures))
