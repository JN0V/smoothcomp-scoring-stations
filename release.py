#!/usr/bin/env python3
"""Publish the station scripts as a GitHub release: installed stations pick it up at their next boot.

Usage: ./release.py [--notes "what changed"]
Tag: vYYYY.MM.DD (then .2, .3... the same day). Needs the GitHub CLI (gh) logged in, a clean
working tree and the current commit pushed. Test on one PC before publishing: every station
of every organization using this repository's releases follows.
"""
import argparse, datetime, hashlib, json, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FILES = ['station-setup.ps1', 'session-start.ps1', 'set-event.ps1', 'role-agent.ps1', 'strings.json']


def run(*cmd):
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--notes', default='Station scripts update.')
    args = ap.parse_args()
    if run('git', 'status', '--porcelain'):
        sys.exit('Uncommitted changes: commit them first.')
    run('git', 'fetch', '--quiet')
    if run('git', 'rev-parse', 'HEAD') != run('git', 'rev-parse', '@{u}'):
        sys.exit('The current commit is not pushed: push it first.')
    tags = set(run('git', 'tag', '--list').split())
    base = 'v' + datetime.date.today().strftime('%Y.%m.%d')
    tag, n = base, 1
    while tag in tags:
        n += 1
        tag = f'{base}.{n}'
    manifest = {'version': tag, 'files': {f: hashlib.sha256((ROOT / 'windows' / f).read_bytes()).hexdigest().upper()
                                          for f in FILES}}
    with tempfile.TemporaryDirectory() as tmp:
        m = Path(tmp) / 'release.json'
        m.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
        run('gh', 'release', 'create', tag, '--target', run('git', 'rev-parse', 'HEAD'), '--title', tag,
            '--notes', args.notes, str(m), *[str(ROOT / 'windows' / f) for f in FILES])
    run('git', 'fetch', '--tags', '--quiet')
    print(f'Published {tag}: stations update at their next boot.')


if __name__ == '__main__':
    main()
