#!/usr/bin/env python3
"""Manager-only immutable source snapshot for real browser acceptance.

Copies product source and manager harnesses, freezes offline assets, reuses
installed dependencies, and verifies the copied source against the source tree.
It never builds, launches a browser, touches user data or changes the original.
"""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import shutil
from datetime import datetime, timezone


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    source = args.source.resolve()
    output = args.output.parent.resolve() / args.output.name
    if not all((source / file).is_file() for file in ('src/App.tsx', 'src-tauri/tauri.conf.json', 'crates/aexus-note-core/Cargo.toml')):
        parser.error('Source must be an Aexus Note cross-platform checkout.')
    if not any(part.startswith('aexus-cross-manager-') for part in output.parts):
        parser.error('Output must be in an explicitly Manager-owned isolated directory.')
    if output.exists() or output.is_symlink():
        parser.error('Output must be a new path; no prior evidence is overwritten.')
    files = set()
    for directory in ('src', 'src-tauri/src', 'scripts/cross', 'public', 'crates'):
        parent = source / directory
        if parent.exists():
            for path in parent.rglob('*'):
                if path.is_file() and '__pycache__' not in path.parts and path.name != '.DS_Store':
                    if path.is_symlink():
                        parser.error('Unexpected source symlink: ' + str(path))
                    files.add(path.relative_to(source))
    for pattern in ('package*.json', 'tsconfig*.json', 'vite.config.*', 'index.html'):
        files.update(path.relative_to(source) for path in source.glob(pattern) if path.is_file())
    before = {str(path): digest(source / path) for path in sorted(files)}
    output.mkdir()
    for relative in sorted(files):
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source / relative, target)
    after = {str(path): digest(source / path) for path in sorted(files)}
    copied = {str(path): digest(output / path) for path in sorted(files)}
    stable = before == after == copied
    report = {'source': str(source), 'snapshot': str(output),
              'capturedAt': datetime.now(timezone.utc).isoformat(),
              'status': 'FROZEN' if stable else 'REJECTED_SOURCE_CHANGED_DURING_COPY',
              'files': copied, 'dependenciesSharedReadOnly': str(source / 'node_modules'),
              'offlineResources': str(output / 'Resources')}
    (output / 'snapshot.json').write_text(json.dumps(report, indent=2) + '\n')
    if not stable:
        raise SystemExit('Source changed during copy. This snapshot is rejected; create a new one.')
    (output / 'node_modules').symlink_to(source / 'node_modules', target_is_directory=True)
    for directory in ('drawio-webapp', 'drawio-bridge'):
        base = source / 'Resources' / directory
        if any(item.is_symlink() for item in base.rglob('*')):
            parser.error('Symlinks are forbidden in offline resources')
        target = output / 'Resources' / directory
        assets = {str(f.relative_to(base)): digest(f) for f in base.rglob('*') if f.is_file()}
        shutil.copytree(base, target)
        for folder in (target, base):
            if {str(f.relative_to(folder)): digest(f) for f in folder.rglob('*') if f.is_file()} != assets:
                parser.error('Offline asset changed while freezing the QA source tree.')
        report[directory] = assets
    (output / 'snapshot.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'status': 'FROZEN', 'snapshot': str(output), 'files': len(files)}))


if __name__ == '__main__':
    main()
